-- The two SliceDnnPolicyDecision tables of chart 0.3.0 with their primary keys, for a database
-- from chart 0.1.0/0.2.0 (which has none). Same tables as sql/pcf-provisioning/SliceDnnPolicyDecision.sql,
-- with the indexes inline and IF NOT EXISTS: a table that exists is left as it is, so this file is
-- safe to run more than once and while a PCF creates the tables itself. Used by the chart's
-- pre-upgrade Job (templates/hooks/pre-upgrade-db.yaml) and as step 0 of pcf-odb-primary-keys.sql.
CREATE TABLE IF NOT EXISTS `SliceDnnPolicyDecision` (
  `Snssai_Sst` INT NOT NULL,
  `Snssai_Sd` VARCHAR(128) NOT NULL,
  `Snssai_SdIsSet` TINYINT(1) NOT NULL,
  `Dnn` VARCHAR(128) NOT NULL,
  `SnssaiIsSet` TINYINT(1) NOT NULL,
  `DnnIsSet` TINYINT(1) NOT NULL,
  `PccRuleIdsIsSet` TINYINT(1) NOT NULL,
  PRIMARY KEY (`Snssai_Sst`, `Snssai_Sd`, `Snssai_SdIsSet`, `Dnn`))
 ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS `SliceDnnPolicyDecision_PccRuleIds` (
  `object_id_Snssai_Sst` INT NOT NULL,
  `object_id_Snssai_Sd` VARCHAR(128) NOT NULL,
  `object_id_Snssai_SdIsSet` TINYINT(1) NOT NULL,
  `object_id_Dnn` VARCHAR(128) NOT NULL,
  `index` BIGINT UNSIGNED NOT NULL,
  `value` TEXT NOT NULL,
  PRIMARY KEY (`object_id_Snssai_Sst`, `object_id_Snssai_Sd`, `object_id_Snssai_SdIsSet`, `object_id_Dnn`, `index`),
  INDEX `object_id_i` (`object_id_Snssai_Sst`, `object_id_Snssai_Sd`, `object_id_Snssai_SdIsSet`, `object_id_Dnn`),
  INDEX `index_i` (`index`),
  CONSTRAINT `SliceDnnPolicyDecision_PccRuleIds_object_id_fk`
    FOREIGN KEY (`object_id_Snssai_Sst`, `object_id_Snssai_Sd`, `object_id_Snssai_SdIsSet`, `object_id_Dnn`)
    REFERENCES `SliceDnnPolicyDecision` (`Snssai_Sst`, `Snssai_Sd`, `Snssai_SdIsSet`, `Dnn`)
    ON DELETE CASCADE)
 ENGINE=InnoDB;
