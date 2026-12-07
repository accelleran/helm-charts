-- SIM lock table of the UDR: OperatorSpecificData, one row per UE with its
-- OperatorSpecificDataContainer map as JSON (operator-specific-data, TS 29.505). The NMS locks a
-- SIM by writing "simLock" (dataType boolean); the UDM reads it before every authentication. The
-- definition is the one in cn5g-udr build/scripts/oai_db_v2.sql, with IF NOT EXISTS so that it
-- also runs on a database that already has it.
-- Without the table the UDR answers 500 to that read and the UDM refuses the authentication, so
-- no UE can register. The init scripts run only on an empty data directory; on an existing
-- database the pre-upgrade Job (hooks.dbUpgrade) runs this file.

USE oai_db;

CREATE TABLE IF NOT EXISTS `OperatorSpecificData` (
  `ueid` varchar(15) NOT NULL,
  `data` json NOT NULL,
  PRIMARY KEY (ueid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;
