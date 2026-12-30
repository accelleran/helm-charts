-- IMS profiles of the UDR (ims-profile, a Firecell extension): ImsSubscriptionData, one row per
-- UE, which the IMS Cx gateway reads, and ImsPublicIdentity, one row per public identity, whose
-- primary key keeps an identity with one UE. The definitions are the ones in cn5g-udr
-- build/scripts/oai_db_v2.sql.
-- The two INSERTs enter the identities of profiles that were stored before ImsPublicIdentity
-- existed; an identity that two UEs share stays with one of them, and no profile is changed.
-- The file can run again on a database that has the tables. The init scripts run only on an empty
-- data directory; on an existing database the pre-upgrade Job (hooks.dbUpgrade) runs this file.

USE oai_db;

CREATE TABLE IF NOT EXISTS `ImsSubscriptionData` (
  `ueid` varchar(20) NOT NULL,
  `impi` varchar(128) NOT NULL,
  `impu` varchar(128) NOT NULL,
  `msisdn` varchar(32) DEFAULT NULL,
  `ims_user_data_xml` mediumtext NOT NULL,
  `updated_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`ueid`) USING BTREE
) ENGINE=InnoDB DEFAULT CHARSET=utf8;

CREATE TABLE IF NOT EXISTS `ImsPublicIdentity` (
  `identity` varchar(128) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  `ueid` varchar(20) NOT NULL,
  PRIMARY KEY (`identity`) USING BTREE,
  KEY `ix_ims_identity_ueid` (`ueid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;

INSERT IGNORE INTO `ImsPublicIdentity` (`identity`, `ueid`)
  SELECT `impu`, `ueid` FROM `ImsSubscriptionData`;
INSERT IGNORE INTO `ImsPublicIdentity` (`identity`, `ueid`)
  SELECT CONCAT('tel:+', TRIM(LEADING '+' FROM `msisdn`)), `ueid`
  FROM `ImsSubscriptionData`
  WHERE LENGTH(TRIM(LEADING '+' FROM `msisdn`)) BETWEEN 6 AND 15;
