package tech.konka.minishop.order;

import com.google.gson.Gson;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.core.Binding;
import org.springframework.amqp.core.BindingBuilder;
import org.springframework.amqp.core.MessageBuilder;
import org.springframework.amqp.core.MessageProperties;
import org.springframework.amqp.core.Queue;
import org.springframework.amqp.core.TopicExchange;
import org.springframework.amqp.rabbit.core.RabbitTemplate;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Publishes "order.placed" to RabbitMQ after a successful payment.
 *
 *   order-service --(exchange "orders", routing key "order.placed")--> queue "notifications"
 *                                                                        --> notification-worker
 *
 * The exchange, queue and binding are declared here AND in the worker (declaring is idempotent),
 * so messages are kept in the queue even if the worker is down when the order is placed.
 */
@Configuration
public class OrderEvents {

    public static final String EXCHANGE = "orders";
    public static final String QUEUE = "notifications";
    public static final String ROUTING_KEY = "order.placed";

    private static final Logger log = LoggerFactory.getLogger(OrderEvents.class);
    private static final Gson GSON = new Gson();

    @Bean TopicExchange ordersExchange() { return new TopicExchange(EXCHANGE, true, false); }
    @Bean Queue notificationsQueue() { return new Queue(QUEUE, true); }
    @Bean Binding notificationsBinding(Queue notificationsQueue, TopicExchange ordersExchange) {
        return BindingBuilder.bind(notificationsQueue).to(ordersExchange).with(ROUTING_KEY);
    }

    /** Small helper bean that sends the event as JSON. */
    @Bean
    Publisher orderPublisher(RabbitTemplate rabbit) {
        return new Publisher(rabbit);
    }

    public static class Publisher {
        private final RabbitTemplate rabbit;

        Publisher(RabbitTemplate rabbit) { this.rabbit = rabbit; }

        public void orderPlaced(CustomerOrder o, String userName, String requestId) {
            Map<String, Object> event = new LinkedHashMap<>();
            event.put("type", ROUTING_KEY);
            event.put("orderId", o.getId());
            event.put("userId", o.getUserId());
            event.put("email", o.getUserEmail());
            event.put("name", userName);
            event.put("total", o.getTotal());
            event.put("currency", o.getCurrency());
            event.put("items", o.getItems().stream().map(i -> Map.of("name", i.getName(), "qty", i.getQty())).toList());
            event.put("city", o.getShipCity());
            event.put("requestId", requestId);

            var props = new MessageProperties();
            props.setContentType(MessageProperties.CONTENT_TYPE_JSON);
            props.setHeader("X-Request-Id", requestId);
            var message = MessageBuilder.withBody(GSON.toJson(event).getBytes(StandardCharsets.UTF_8))
                    .andProperties(props).build();
            try {
                rabbit.send(EXCHANGE, ROUTING_KEY, message);
                log.info("published {} orderId={} requestId={}", ROUTING_KEY, o.getId(), requestId);
            } catch (Exception e) {
                // The order is paid and saved; a missing email must not fail the checkout.
                log.warn("could not publish {} orderId={}: {}", ROUTING_KEY, o.getId(), e.getMessage());
            }
        }
    }

}
