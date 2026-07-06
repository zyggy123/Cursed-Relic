CREATE TABLE IF NOT EXISTS `custom_cursed_leaderboard` (
  `guid` INT UNSIGNED NOT NULL COMMENT 'Player GUID',
  `playerName` VARCHAR(50) NOT NULL COMMENT 'Player Name',
  `timesCursed` INT UNSIGNED DEFAULT 0 COMMENT 'Number of times they acquired the curse',
  `timesDied` INT UNSIGNED DEFAULT 0 COMMENT 'Number of times they died with the curse',
  `totalTimeSeconds` INT UNSIGNED DEFAULT 0 COMMENT 'Total time holding the curse in seconds',
  PRIMARY KEY (`guid`)
);
