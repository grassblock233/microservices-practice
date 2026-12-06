package com.zjgsu.lht.notification.controller;

import com.zjgsu.lht.notification.dto.NotificationResponse;
import com.zjgsu.lht.notification.service.NotificationService;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/notifications/orders")
public class NotificationController {
    private final NotificationService notifications;

    NotificationController(NotificationService notifications) {
        this.notifications = notifications;
    }

    @GetMapping("/{orderNo}")
    public ResponseEntity<NotificationResponse> find(@PathVariable String orderNo,
            @RequestHeader(value = "X-User-Id", required = false) String caller) {
        if (caller == null || caller.isBlank()) return ResponseEntity.notFound().build();
        return ResponseEntity.of(notifications.findByUserIdAndOrderNo(caller, orderNo));
    }
}
