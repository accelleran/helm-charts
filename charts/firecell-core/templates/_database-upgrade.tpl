{{/*
The schema upgrade steps of the database Jobs (shell lines at 14 spaces, for a `- |` script
block): widen the old callback URI columns, create MbsSubscriptionData, OperatorSpecificData
(SIM lock), the IMS profile tables and the SliceDnnPolicyDecision tables when missing, and add the PCF ODB primary keys
(hooks.dbUpgrade.pcfPrimaryKeys) after a duplicate-key check. Every step is a no-op on a
database that has it. Used by the pre-upgrade Job (templates/hooks/pre-upgrade-db.yaml, mode
single) and the post-install/post-upgrade schema Job (templates/database/schema-job.yaml, mode
pxc). Needs MYSQL_ROOT_PASSWORD and MYSQL_DB in the environment. dict: root, host (the
database address of the Job: firecell-5gc.dbJobHost).
*/}}
{{- define "firecell-5gc.dbUpgradeSteps" }}
{{- $h := .host }}
{{- $dbu := (.root.Values.hooks | default dict).dbUpgrade | default dict }}
              for tc in Amf3GppAccessRegistration.deregCallbackUri Amf3GppAccessRegistration.pcscfRestorationCallbackUri SdmSubscriptions.callbackReference SmfRegistrations.deregCallbackUri SmfRegistrations.pcscfRestorationCallbackUri; do
                t="${tc%%.*}"; c="${tc#*.}"
                COL=$(mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" -N -e "SELECT IS_NULLABLE FROM information_schema.columns WHERE table_schema='${MYSQL_DB}' AND table_name='${t}' AND column_name='${c}' AND character_maximum_length < 255;")
                [ -n "${COL}" ] || continue
                NN=""; [ "${COL}" = "NO" ] && NN=" NOT NULL"
                echo "[db-upgrade] Widening ${t}.${c} to varchar(255)"
                mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" -e "ALTER TABLE \`${t}\` MODIFY \`${c}\` varchar(255)${NN};"
              done
              echo "[db-upgrade] Creating MbsSubscriptionData if missing"
              mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" <<'FIRECELL_DB_UPGRADE_SQL'
{{ .root.Files.Get "sql/oai_db-5mbs.sql" | replace "USE oai_db;" "-- (database: mysql.database, selected on the command line)" | indent 14 }}
              FIRECELL_DB_UPGRADE_SQL
              echo "[db-upgrade] Creating OperatorSpecificData (SIM lock) if missing"
              mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" <<'FIRECELL_DB_UPGRADE_SQL'
{{ .root.Files.Get "sql/oai_db-sim-lock.sql" | replace "USE oai_db;" "-- (database: mysql.database, selected on the command line)" | indent 14 }}
              FIRECELL_DB_UPGRADE_SQL
              echo "[db-upgrade] Creating ImsSubscriptionData and ImsPublicIdentity (IMS profiles) if missing"
              mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" <<'FIRECELL_DB_UPGRADE_SQL'
{{ .root.Files.Get "sql/oai_db-ims-profile.sql" | replace "USE oai_db;" "-- (database: mysql.database, selected on the command line)" | indent 14 }}
              FIRECELL_DB_UPGRADE_SQL
              # Chart 0.1.0/0.2.0 databases have no SliceDnnPolicyDecision tables, and a PCF image
              # older than accelleran/cn5g-pcf#69 creates them at run time without a key. Create them
              # here first, with the key (sql/upgrade/pcf-slicednn-tables.sql: IF NOT EXISTS, indexes
              # inline, so a table that exists, also one a PCF creates meanwhile, is left to the key
              # check below). This runs also with pcfPrimaryKeys false.
              echo "[db-upgrade] Creating SliceDnnPolicyDecision and SliceDnnPolicyDecision_PccRuleIds if missing (with their primary keys)"
              mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" <<'FIRECELL_DB_UPGRADE_SQL'
{{ .root.Files.Get "sql/upgrade/pcf-slicednn-tables.sql" | indent 14 }}
              FIRECELL_DB_UPGRADE_SQL
              {{- if eq (include "firecell-5gc.flag" (list $dbu.pcfPrimaryKeys true)) "true" }}
              # <table>:<key columns>, as in sql/pcf-provisioning/*.sql (accelleran/cn5g-pcf#69).
              PCF_PK_TABLES="DnnPolicyDecision_PccRuleIds:object_id,index
                PccRuleODB_RefQosData:object_id,index
                PccRuleODB_RefAltQosParams:object_id,index
                PccRuleODB_RefTcData:object_id,index
                PccRuleODB_RefChgData:object_id,index
                PccRuleODB_RefChgN3gData:object_id,index
                PccRuleODB_RefUmData:object_id,index
                PccRuleODB_RefUmN3gData:object_id,index
                PccRuleODB_RefQosMon:object_id,index
                SlicePolicyDecision_PccRuleIds:object_id_Sst,object_id_Sd,object_id_SdIsSet,index
                SupiPolicyDecision_PccRuleIds:object_id,index
                SliceDnnPolicyDecision_PccRuleIds:object_id_Snssai_Sst,object_id_Snssai_Sd,object_id_Snssai_SdIsSet,object_id_Dnn,index"
              echo "[db-upgrade] Checking the primary keys of the PCF ODB container tables"
              PK_TODO=""
              PK_DUP=""
              for spec in ${PCF_PK_TABLES}; do
                t="${spec%%:*}"
                KL="\`$(echo "${spec#*:}" | sed 's/,/`, `/g')\`"
                N=$(mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${MYSQL_DB}' AND table_name='${t}';")
                [ "${N}" = "1" ] || continue
                N=$(mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" -N -e "SELECT COUNT(*) FROM information_schema.table_constraints WHERE table_schema='${MYSQL_DB}' AND table_name='${t}' AND constraint_type='PRIMARY KEY';")
                [ "${N}" = "0" ] || continue
                N=$(mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" -N -e "SELECT COUNT(*) FROM (SELECT 1 FROM \`${t}\` GROUP BY ${KL} HAVING COUNT(*) > 1) AS dup_keys;")
                if [ "${N}" != "0" ]; then
                  echo "[db-upgrade] ERROR: ${t} has no primary key and ${N} (${KL}) value(s) held by more than one row" >&2
                  PK_DUP="${PK_DUP} ${t}"
                else
                  PK_TODO="${PK_TODO} ${spec}"
                fi
              done
              if [ -n "${PK_DUP}" ]; then
                echo "[db-upgrade] FATAL: duplicate keys in${PK_DUP}; no primary key was added and no row was deleted. Find them with SELECT <key columns>, COUNT(*) FROM <table> GROUP BY <key columns> HAVING COUNT(*) > 1, remove the extra rows, then run the upgrade again" >&2
                exit 1
              fi
              for spec in ${PK_TODO}; do
                t="${spec%%:*}"
                KL="\`$(echo "${spec#*:}" | sed 's/,/`, `/g')\`"
                echo "[db-upgrade] Adding PRIMARY KEY (${KL}) to ${t}"
                # A row written between the check and this ALTER (the old PCF still runs) can
                # make it fail with ERROR 1062; say what to do instead of a bare error.
                # The ALTER waits for the table's metadata lock; an open PCF transaction on the
                # table holds it, so the wait is capped at 10 s (ERROR 1205) instead of the
                # Job deadline.
                if ! mysql -h {{ $h }} -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DB}" -e "SET SESSION lock_wait_timeout = 10; ALTER TABLE \`${t}\` ADD PRIMARY KEY (${KL});"; then
                  echo "[db-upgrade] FATAL: adding the primary key to ${t} failed (see the error above; ERROR 1062 = a duplicate key written after the check, ERROR 1205 = a transaction held the table for more than 10 s). Tables keyed before it keep their key; no row was deleted. Remove the extra rows (1062) or just run the upgrade again (1205)" >&2
                  exit 1
                fi
              done
              {{- else }}
              echo "[db-upgrade] hooks.dbUpgrade.pcfPrimaryKeys is false: PCF ODB primary keys not checked (run sql/upgrade/pcf-odb-primary-keys.sql by hand)"
              {{- end }}
{{- end -}}
