package com.zjgsu.lht.messaging;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.rabbit.core.RabbitTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.event.TransactionPhase;
import org.springframework.transaction.event.TransactionalEventListener;
import tools.jackson.databind.json.JsonMapper;

@Component
public class OrderPublisher {
    private static final Logger log = LoggerFactory.getLogger(OrderPublisher.class);
    private final RabbitTemplate rabbit;
    private final JsonMapper json;

    public OrderPublisher(RabbitTemplate rabbit, JsonMapper json) {
        this.rabbit = rabbit;
        this.json = json;
    }

    @TransactionalEventListener(phase = TransactionPhase.AFTER_COMMIT)
    public void publish(OrderCreated event) {
        try {
            rabbit.convertAndSend(OrderMessaging.EXCHANGE, OrderMessaging.ROUTING_KEY, json.writeValueAsString(event));
            log.info("event=order_notification_sent eventId={} orderNo={}", event.eventId(), event.orderNo());
        } catch (RuntimeException ex) {
            log.error("event=order_notification_send_failed eventId={} orderNo={}", event.eventId(), event.orderNo(), ex);
        }
    }
}
