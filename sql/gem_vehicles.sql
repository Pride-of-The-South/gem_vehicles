-- =============================================================================
-- gem_vehicles :: SQL Schema for Owned Vehicles & Access Control
-- Compatible with oxmysql (MariaDB / MySQL 8+)
-- (Auto-created on server start if oxmysql is running!)
-- =============================================================================

CREATE TABLE IF NOT EXISTS `gem_owned_vehicles` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `plate` VARCHAR(16) NOT NULL UNIQUE,
    `owner_identifier` VARCHAR(80) NOT NULL,
    `owner_name` VARCHAR(64) NOT NULL DEFAULT '',
    `model` VARCHAR(64) NOT NULL,
    `model_hash` BIGINT NOT NULL DEFAULT 0,
    `access_mode` VARCHAR(24) NOT NULL DEFAULT 'owner',
    `locked` TINYINT(1) NOT NULL DEFAULT 0,
    `shared_with` LONGTEXT NOT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    INDEX `idx_owner_identifier` (`owner_identifier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
