package com.zjgsu.lht.service;

import com.zjgsu.lht.dto.OrderDtos;
import com.zjgsu.lht.dto.StockDtos;
import com.zjgsu.lht.repository.OrderRepository;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.amqp.AmqpException;
import org.springframework.amqp.rabbit.core.RabbitTemplate;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.json.JsonMapper;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

@SpringBootTest
@ActiveProfiles("test")
class OrderMessagingTest {
    @Autowired OrderWriter writer;
    @Autowired OrderRepository orders;
    @Autowired PlatformTransactionManager transactions;
    @Autowired JsonMapper json;
    @MockitoBean RabbitTemplate rabbit;

    @Test
    void sendsOneEventOnlyAfterCommit() {
        String orderNo = UUID.randomUUID().toString();
        new TransactionTemplate(transactions).executeWithoutResult(status -> {
            save(orderNo);
            verify(rabbit, never()).convertAndSend(anyString(), anyString(), anyString());
        });

        var payload = ArgumentCaptor.forClass(String.class);
        verify(rabbit).convertAndSend(eq("order.exchange"), eq("order.created"), payload.capture());
        var event = json.readTree(payload.getValue());
        assertEquals(6, event.size());
        assertDoesNotThrow(() -> UUID.fromString(event.get("eventId").stringValue()));
        assertEquals("OrderCreated", event.get("type").stringValue());
        assertEquals(orderNo, event.get("orderNo").stringValue());
        assertEquals("student-1", event.get("userId").stringValue());
        assertEquals(10L, event.get("merchantId").asLong());
        assertDoesNotThrow(() -> Instant.parse(event.get("occurredAt").stringValue()));
        assertTrue(orders.findByOrderNo(orderNo).isPresent());
    }

    @Test
    void rollbackDoesNotSendAnEvent() {
        String orderNo = UUID.randomUUID().toString();
        new TransactionTemplate(transactions).executeWithoutResult(status -> {
            save(orderNo);
            status.setRollbackOnly();
        });
        verify(rabbit, never()).convertAndSend(anyString(), anyString(), anyString());
        assertTrue(orders.findByOrderNo(orderNo).isEmpty());
    }

    @Test
    void sendFailureDoesNotUndoTheOrder() {
        String orderNo = UUID.randomUUID().toString();
        doThrow(new AmqpException("broker unavailable"))
                .when(rabbit).convertAndSend(eq("order.exchange"), eq("order.created"), anyString());
        assertEquals(orderNo, save(orderNo).orderNo());
        verify(rabbit).convertAndSend(eq("order.exchange"), eq("order.created"), anyString());
        assertTrue(orders.findByOrderNo(orderNo).isPresent());
    }

    private OrderDtos.Response save(String orderNo) {
        return writer.save(orderNo, new OrderDtos.Request("student-1", 10L,
                        List.of(new OrderDtos.ItemRequest(1L, 1)), "测试地址", null),
                List.of(new StockDtos.Snapshot(1L, "鸡腿饭", new BigDecimal("12.50"), 1)));
    }
}
