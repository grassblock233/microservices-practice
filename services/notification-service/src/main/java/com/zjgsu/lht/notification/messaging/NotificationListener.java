package com.zjgsu.lht.notification.messaging;

import com.zjgsu.lht.notification.service.NotificationService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.rabbit.annotation.RabbitListener;
import org.springframework.stereotype.Component;
import tools.jackson.databind.json.JsonMapper;

import java.time.Instant;
import java.util.regex.Pattern;

@Component
public class NotificationListener {
    private static final Logger log = LoggerFactory.getLogger(NotificationListener.class);
    private static final Pattern UUID = Pattern.compile("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern USER_ID = Pattern.compile("[A-Za-z0-9_-]{1,64}");
    private final JsonMapper json;
    private final NotificationService notifications;

    NotificationListener(JsonMapper json, NotificationService notifications) {
        this.json = json;
        this.notifications = notifications;
    }

    @RabbitListener(queues = OrderMessaging.QUEUE)
    public void receive(String payload) {
        var event = json.readValue(payload, OrderCreated.class);
        if (event == null || !"OrderCreated".equals(event.type()) || !matches(UUID, event.eventId())
                || !matches(UUID, event.orderNo()) || !matches(USER_ID, event.userId())
                || event.merchantId() == null || event.merchantId() <= 0
                || event.occurredAt() == null || !event.occurredAt().endsWith("Z")) {
            throw new IllegalArgumentException("Invalid OrderCreated event");
        }
        Instant.parse(event.occurredAt());
        var result = notifications.recordOrderCreated(event.eventId(), event.orderNo(), event.userId());
        String logEvent = switch (result) {
            case CREATED -> "order_notification_created";
            case DUPLICATE -> "order_notification_duplicate";
        };
        log.info("event={} eventId={} orderNo={}", logEvent, event.eventId(), event.orderNo());
    }

    private static boolean matches(Pattern pattern, String value) {
        return value != null && pattern.matcher(value).matches();
    }

    record OrderCreated(String eventId, String type, String orderNo, String userId, Long merchantId, String occurredAt) {
    }
}
