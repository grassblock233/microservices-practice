package com.zjgsu.lht.notification.service;

import com.zjgsu.lht.notification.model.Notification;
import jakarta.persistence.EntityManager;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
class NotificationWriter {
    private final EntityManager entities;

    NotificationWriter(EntityManager entities) {
        this.entities = entities;
    }

    @Transactional
    public void insert(Notification notification) {
        entities.persist(notification);
        entities.flush();
    }
}
