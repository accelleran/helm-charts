-- Operator specific data of the UDR (cn5g-udr operator-specific-data, TS 29.505; an
-- OperatorSpecificDataContainer map as JSON). Firecell keeps the SIM lock there ("simLock",
-- dataType boolean): the UDM refuses to authenticate a locked SIM. The same table as
-- build/scripts/oai_db_v2.sql of cn5g-udr, made idempotent so that it also runs on a database
-- that has the other tables.
-- Runs once, when the MySQL data directory is first initialised, like the other init scripts; on a
-- running database run this file with mysql (the pre-upgrade Job does).

USE oai_db;

CREATE TABLE IF NOT EXISTS `OperatorSpecificData` (
  `ueid` varchar(15) NOT NULL,
  `data` json NOT NULL,
  PRIMARY KEY (ueid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;
