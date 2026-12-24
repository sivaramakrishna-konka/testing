package tech.konka.minishop.order;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.RestClientException;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;

/**
 * Checkout, step by step:
 *   1. read the user's cart from cart-service
 *   2. ask product-service for the real price and stock of each item
 *      (never trust prices sent by the browser or kept in the cart)
 *   3. save the order as PENDING_PAYMENT in Postgres (so even failed attempts are recorded)
 *   4. ask payment-service to charge the card (mock)
 *   5. declined -> PAYMENT_FAILED, answer 402; approved -> PAID
 *   6. publish "order.placed" to RabbitMQ (notification-worker sends the "email")
 *   7. empty the cart
 */
@Service
public class OrderService {

    private static final Logger log = LoggerFactory.getLogger(OrderService.class);

    private final OrderRepository orders;
    private final Clients clients;
    private final OrderEvents.Publisher events;

    public OrderService(OrderRepository orders, Clients clients, OrderEvents.Publisher events) {
        this.orders = orders;
        this.clients = clients;
        this.events = events;
    }

    public OrderController.OrderView checkout(long userId, String email, String name,
                                              OrderController.CheckoutRequest req, String rid) {
        // 1. cart
        Clients.Cart cart;
        try {
            cart = clients.getCart(userId, rid);
        } catch (RestClientException e) {
            throw unavailable("cart-service", e, rid);
        }
        if (cart == null || cart.items() == null || cart.items().isEmpty()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "your cart is empty");
        }

        // 2 + 3. real prices, then save as PENDING_PAYMENT
        CustomerOrder order = new CustomerOrder(userId, email, req.address());
        for (Clients.CartItem item : cart.items()) {
            Clients.Product p;
            try {
                p = clients.getProduct(item.productId(), rid);
            } catch (HttpClientErrorException.NotFound e) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "a product in your cart no longer exists");
            } catch (RestClientException e) {
                throw unavailable("product-service", e, rid);
            }
            if (p.stock() < item.qty()) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "only " + p.stock() + " left of " + p.name());
            }
            order.addItem(new OrderItem(p.id(), p.name(), p.image(), p.price(), item.qty()));
        }
        order = orders.save(order);
        log.info("order created orderId={} userId={} total={} items={} requestId={}",
                order.getId(), userId, order.getTotal(), order.getItems().size(), rid);

        // 4. payment
        var card = req.payment();
        Clients.ChargeResult result;
        try {
            result = clients.charge(new Clients.ChargeRequest("MS-" + order.getId(), order.getTotal(), order.getCurrency(),
                    card.cardNumber(), card.cardName(), card.expiry(), card.cvv()), rid);
        } catch (RestClientException e) {
            order.markFailed("payment service unavailable", null, null);
            orders.save(order);
            throw unavailable("payment-service", e, rid);
        }

        // 5. result
        if (result == null || !"approved".equals(result.status())) {
            String reason = result == null ? "no answer from payment service" : result.reason();
            order.markFailed(reason, result == null ? null : result.brand(), result == null ? null : result.last4());
            orders.save(order);
            log.info("payment declined orderId={} reason={} requestId={}", order.getId(), reason, rid);
            throw new ResponseStatusException(HttpStatus.PAYMENT_REQUIRED, "payment declined: " + reason);
        }
        order.markPaid(result.transactionId(), result.brand(), result.last4());
        order = orders.save(order);
        log.info("order paid orderId={} txn={} requestId={}", order.getId(), result.transactionId(), rid);

        // 6. event (failure is logged, not fatal)
        events.orderPlaced(order, name, rid);

        // 7. empty the cart (failure is logged, not fatal)
        try {
            clients.clearCart(userId, rid);
        } catch (RestClientException e) {
            log.warn("could not clear cart userId={}: {}", userId, e.getMessage());
        }
        return OrderController.OrderView.of(order);
    }

    @Transactional(readOnly = true)
    public List<OrderController.OrderView> list(long userId) {
        return orders.findByUserIdOrderByCreatedAtDesc(userId).stream().map(OrderController.OrderView::of).toList();
    }

    @Transactional(readOnly = true)
    public OrderController.OrderView get(long userId, long id) {
        return orders.findByIdAndUserId(id, userId).map(OrderController.OrderView::of)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "order not found"));
    }

    private ResponseStatusException unavailable(String service, Exception e, String rid) {
        log.error("{} call failed requestId={}: {}", service, rid, e.getMessage());
        return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, service + " is not responding, try again");
    }
}
