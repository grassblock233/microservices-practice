package com.zjgsu.lht.service;

import com.zjgsu.lht.client.DishClient;
import com.zjgsu.lht.client.UserClient;
import com.zjgsu.lht.dto.OrderDtos;
import com.zjgsu.lht.exception.ApiException;
import com.zjgsu.lht.repository.OrderItemRepository;
import com.zjgsu.lht.repository.OrderRepository;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verifyNoInteractions;

class OrderCreationDisabledTest {
    @Test
    void rejectsCreationWithoutCallingDownstreamOrSavingOrders() {
        var users = mock(UserClient.class);
        var dishes = mock(DishClient.class);
        var writer = mock(OrderWriter.class);
        var orders = mock(OrderRepository.class);
        var items = mock(OrderItemRepository.class);
        var service = new OrderService(users, dishes, writer, orders, items, new OrderCreationSwitch(false));
        var request = new OrderDtos.Request("student-1", 10L,
                List.of(new OrderDtos.ItemRequest(1L, 1)), "宿舍1幢", null);

        var error = assertThrows(ApiException.class, () -> service.createOrder(request));

        assertEquals(503, error.status);
        assertEquals("ORDER_CREATION_DISABLED", error.code);
        verifyNoInteractions(users, dishes, writer, orders, items);
    }
}
