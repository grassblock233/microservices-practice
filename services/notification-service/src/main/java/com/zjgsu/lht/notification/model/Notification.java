package com.zjgsu.lht.notification.model;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Index;
import jakarta.persistence.Table;

@Entity
@Table(name = "notifications", indexes = @Index(name = "idx_notifications_user_order", columnList = "user_id,order_no"))
public class Notification {
    @Id
    @Column(length = 36)
    private String eventId;
    @Column(nullable = false, length = 36)
    private String orderNo;
    @Column(nullable = false, length = 64)
    private String userId;
    @Column(nullable = false, length = 128)
    private String message;

    protected Notification() {
    }

    public Notification(String eventId, String orderNo, String userId, String message) {
        this.eventId = eventId;
        this.orderNo = orderNo;
        this.userId = userId;
        this.message = message;
    }

    public String eventId() { return eventId; }
    public String orderNo() { return orderNo; }
    public String message() { return message; }
}
