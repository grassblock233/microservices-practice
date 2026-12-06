package com.zjgsu.lht.notification.messaging;

import org.springframework.amqp.core.BindingBuilder;
import org.springframework.amqp.core.Declarables;
import org.springframework.amqp.core.DirectExchange;
import org.springframework.amqp.core.QueueBuilder;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

@Configuration(proxyBeanMethods = false)
class OrderMessaging {
    static final String QUEUE = "order.notification.queue";

    @Bean
    Declarables orderNotificationTopology() {
        var exchange = new DirectExchange("order.exchange", true, false);
        var deadExchange = new DirectExchange("order.dlx", true, false);
        var queue = QueueBuilder.durable(QUEUE)
                .deadLetterExchange(deadExchange.getName()).deadLetterRoutingKey("failed").build();
        var deadQueue = QueueBuilder.durable("order.notification.dead").build();
        return new Declarables(exchange, deadExchange, queue, deadQueue,
                BindingBuilder.bind(queue).to(exchange).with("order.created"),
                BindingBuilder.bind(deadQueue).to(deadExchange).with("failed"));
    }
}
