-- Primary keys of the 12 PCF ODB container tables, by hand: for an external database, a Percona
-- XtraDB Cluster, or an install with hooks.dbUpgrade.enabled=false. The chart's pre-upgrade Job
-- (templates/hooks/pre-upgrade-db.yaml) runs the same steps on the chart's MySQL.
-- Keys as in sql/pcf-provisioning/*.sql and accelleran/cn5g-pcf#69 database/*.sql. Plain SQL, run in
-- the PCF database (oai_db) with the mysql client. Nothing here deletes a row.
--
-- Percona XtraDB Cluster: with the default wsrep_OSU_method TOI, "All other writes must wait until
-- the DDL statement is executed" on the whole cluster, and a long transaction on the same table is
-- rolled back with a deadlock error at commit (Percona XtraDB Cluster 8.4 docs, "Online schema
-- upgrade"). These tables are small, but run step 3 in a maintenance window.
--
-- SliceDnnPolicyDecision_PccRuleIds is in the chart since 0.3.0; older PCF images also create it at
-- run time, without a key. Step 1 lists it if it exists.

-- Step 1: the tables that exist and have no primary key. Only these need steps 2 and 3.
SELECT t.table_name AS table_without_pk
FROM information_schema.tables t
LEFT JOIN information_schema.table_constraints c
  ON c.table_schema = t.table_schema AND c.table_name = t.table_name AND c.constraint_type = 'PRIMARY KEY'
WHERE t.table_schema = DATABASE() AND c.constraint_name IS NULL
  AND t.table_name IN ('DnnPolicyDecision_PccRuleIds', 'PccRuleODB_RefQosData', 'PccRuleODB_RefAltQosParams', 'PccRuleODB_RefTcData', 'PccRuleODB_RefChgData', 'PccRuleODB_RefChgN3gData', 'PccRuleODB_RefUmData', 'PccRuleODB_RefUmN3gData', 'PccRuleODB_RefQosMon', 'SlicePolicyDecision_PccRuleIds', 'SupiPolicyDecision_PccRuleIds', 'SliceDnnPolicyDecision_PccRuleIds');

-- Step 2: duplicate keys. Run the line of each table that step 1 listed (a line for a missing table
-- fails with ERROR 1146). Every result must be 0. If one is not, list the rows with the same query
-- without the outer COUNT, decide which PCC rule reference to keep, delete the others, and run the
-- line again. Step 3 fails on such a table with ERROR 1062 and changes nothing there.

SELECT 'DnnPolicyDecision_PccRuleIds' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `DnnPolicyDecision_PccRuleIds` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefQosData' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefQosData` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefAltQosParams' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefAltQosParams` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefTcData' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefTcData` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefChgData' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefChgData` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefChgN3gData' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefChgN3gData` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefUmData' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefUmData` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefUmN3gData' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefUmN3gData` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'PccRuleODB_RefQosMon' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `PccRuleODB_RefQosMon` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'SlicePolicyDecision_PccRuleIds' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `SlicePolicyDecision_PccRuleIds` GROUP BY `object_id_Sst`, `object_id_Sd`, `object_id_SdIsSet`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'SupiPolicyDecision_PccRuleIds' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `SupiPolicyDecision_PccRuleIds` GROUP BY `object_id`, `index` HAVING COUNT(*) > 1) AS d;
SELECT 'SliceDnnPolicyDecision_PccRuleIds' AS tbl, COUNT(*) AS duplicate_keys FROM (SELECT 1 FROM `SliceDnnPolicyDecision_PccRuleIds` GROUP BY `object_id_Snssai_Sst`, `object_id_Snssai_Sd`, `object_id_Snssai_SdIsSet`, `object_id_Dnn`, `index` HAVING COUNT(*) > 1) AS d;

-- Step 3: add the keys. Run the line of each table that step 1 listed; then step 1 lists none.
-- A line for a table that already has its key fails with ERROR 1068 and changes nothing.
ALTER TABLE `DnnPolicyDecision_PccRuleIds` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefQosData` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefAltQosParams` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefTcData` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefChgData` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefChgN3gData` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefUmData` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefUmN3gData` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `PccRuleODB_RefQosMon` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `SlicePolicyDecision_PccRuleIds` ADD PRIMARY KEY (`object_id_Sst`, `object_id_Sd`, `object_id_SdIsSet`, `index`);
ALTER TABLE `SupiPolicyDecision_PccRuleIds` ADD PRIMARY KEY (`object_id`, `index`);
ALTER TABLE `SliceDnnPolicyDecision_PccRuleIds` ADD PRIMARY KEY (`object_id_Snssai_Sst`, `object_id_Snssai_Sd`, `object_id_Snssai_SdIsSet`, `object_id_Dnn`, `index`);
