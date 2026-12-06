package com.zjgsu.lht.messaging;

public record OrderCreated(String eventId, String type, String orderNo, String userId,
                           Long merchantId, String occurredAt) {
}
