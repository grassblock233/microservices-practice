SET NAMES utf8mb4;
USE campus_notification;

CREATE TABLE IF NOT EXISTS notifications (
    event_id VARCHAR(36) NOT NULL PRIMARY KEY,
    order_no VARCHAR(36) NOT NULL,
    user_id VARCHAR(64) COLLATE utf8mb4_bin NOT NULL,
    message VARCHAR(128) NOT NULL,
    KEY idx_notifications_user_order (user_id, order_no)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
