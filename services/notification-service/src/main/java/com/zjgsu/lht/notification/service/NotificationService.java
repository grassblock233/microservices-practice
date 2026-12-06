package com.zjgsu.lht.notification.service;

import com.zjgsu.lht.notification.dto.NotificationResponse;
import com.zjgsu.lht.notification.model.Notification;
import com.zjgsu.lht.notification.repository.NotificationRepository;
import org.springframework.stereotype.Service;

import java.util.Optional;

@Service
public class NotificationService {
    private final NotificationWriter writer;
    private final NotificationRepository notifications;

    NotificationService(NotificationWriter writer, NotificationRepository notifications) {
        this.writer = writer;
        this.notifications = notifications;
    }

    public Optional<NotificationResponse> findByUserIdAndOrderNo(String userId, String orderNo) {
        return notifications.findFirstByUserIdAndOrderNoOrderByEventIdAsc(userId, orderNo)
                .map(n -> new NotificationResponse(n.eventId(), n.orderNo(), n.message()));
    }

    public RecordResult recordOrderCreated(String eventId, String orderNo, String userId) {
        try {
            writer.insert(new Notification(eventId, orderNo, userId, "订单已创建"));
            return RecordResult.CREATED;
        } catch (RuntimeException ex) {
            // The separate writer transaction has already rolled back before checking for a duplicate.
            if (!notifications.existsById(eventId)) throw ex;
            return RecordResult.DUPLICATE;
        }
    }

    public enum RecordResult {
        CREATED, DUPLICATE
    }
}
