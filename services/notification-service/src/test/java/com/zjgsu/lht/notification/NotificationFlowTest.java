package com.zjgsu.lht.notification;

import com.zjgsu.lht.notification.messaging.NotificationListener;
import com.zjgsu.lht.notification.repository.NotificationRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.test.web.servlet.MockMvc;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest(properties = {
        "spring.cloud.discovery.enabled=false",
        "spring.cloud.nacos.discovery.enabled=false",
        "spring.cloud.service-registry.auto-registration.enabled=false",
        "spring.rabbitmq.listener.simple.auto-startup=false",
        "spring.datasource.url=jdbc:h2:mem:notification-test",
        "spring.datasource.username=sa",
        "spring.datasource.password=",
        "spring.jpa.hibernate.ddl-auto=create-drop"
})
@AutoConfigureMockMvc
class NotificationFlowTest {
    private static final String ORDER_NO = "cc70cf18-eda1-4223-8a54-ac9b6bc40f14";
    private static final String EVENT = """
            {"eventId":"19d65981-893f-4bae-aaeb-093814fbcd2a","type":"OrderCreated",
             "orderNo":"cc70cf18-eda1-4223-8a54-ac9b6bc40f14","userId":"student-1",
             "merchantId":10,"occurredAt":"2026-12-06T04:30:00Z"}
            """;

    @Autowired NotificationListener listener;
    @Autowired NotificationRepository notifications;
    @Autowired MockMvc mvc;

    @BeforeEach
    void clearNotifications() {
        notifications.deleteAll();
    }

    @Test
    void duplicateDeliveryStillCreatesOnlyOneNotification() {
        listener.receive(EVENT);
        listener.receive(EVENT);
        assertEquals(1L, notifications.count());
    }

    @Test
    void onlyOwnerCanReadTheNotification() throws Exception {
        String path = "/api/notifications/orders/" + ORDER_NO;
        mvc.perform(get(path).header("X-User-Id", "student-1")).andExpect(status().isNotFound());
        listener.receive(EVENT);
        mvc.perform(get(path).header("X-User-Id", "student-1"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.orderNo").value(ORDER_NO));
        mvc.perform(get(path).header("X-User-Id", "student-2")).andExpect(status().isNotFound());
        mvc.perform(get(path)).andExpect(status().isNotFound());
    }

    @Test
    void invalidEventIsRejectedBeforeWriting() {
        assertThrows(IllegalArgumentException.class, () -> listener.receive(EVENT.replace("OrderCreated", "OrderPaid")));
        assertEquals(0L, notifications.count());
    }
}
