package com.zjgsu.lht.notification.repository;

import com.zjgsu.lht.notification.model.Notification;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.Optional;

public interface NotificationRepository extends JpaRepository<Notification, String> {
    Optional<Notification> findFirstByUserIdAndOrderNoOrderByEventIdAsc(String userId, String orderNo);
}
