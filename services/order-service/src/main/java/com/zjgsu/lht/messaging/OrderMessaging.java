package com.zjgsu.lht.messaging;

import org.springframework.amqp.core.BindingBuilder;
import org.springframework.amqp.core.Declarables;
import org.springframework.amqp.core.DirectExchange;
import org.springframework.amqp.core.QueueBuilder;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

@Configuration(proxyBeanMethods = false)
class OrderMessaging {
    static final String EXCHANGE = "order.exchange";
    static final String ROUTING_KEY = "order.created";

    @Bean
    Declarables orderNotificationTopology() {
        var exchange = new DirectExchange(EXCHANGE, true, false);
        var deadExchange = new DirectExchange("order.dlx", true, false);
        var queue = QueueBuilder.durable("order.notification.queue")
                .deadLetterExchange(deadExchange.getName()).deadLetterRoutingKey("failed").build();
        var deadQueue = QueueBuilder.durable("order.notification.dead").build();
        return new Declarables(exchange, deadExchange, queue, deadQueue,
                BindingBuilder.bind(queue).to(exchange).with(ROUTING_KEY),
                BindingBuilder.bind(deadQueue).to(deadExchange).with("failed"));
    }
}
