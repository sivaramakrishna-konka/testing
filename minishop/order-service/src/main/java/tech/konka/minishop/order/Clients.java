package tech.konka.minishop.order;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

import java.math.BigDecimal;
import java.util.List;

/**
 * HTTP calls to the other services, straight over the Docker network (not through the gateway).
 * Timeouts matter: without them, one slow service would make checkout hang forever.
 */
@Component
public class Clients {

    public record CartItem(String productId, int qty) {}
    public record Cart(List<CartItem> items) {}
    public record Product(String id, String name, String image, BigDecimal price, int stock) {}
    public record ChargeRequest(String orderRef, BigDecimal amount, String currency,
                                String cardNumber, String cardName, String expiry, String cvv) {}
    public record ChargeResult(String status, String transactionId, String brand, String last4, String reason) {}

    private final RestClient cart;
    private final RestClient product;
    private final RestClient payment;

    public Clients(RestClient.Builder builder,
                   @Value("${services.cart}") String cartUrl,
                   @Value("${services.product}") String productUrl,
                   @Value("${services.payment}") String paymentUrl) {
        var factory = new SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(2_000);
        factory.setReadTimeout(5_000);
        this.cart = builder.clone().requestFactory(factory).baseUrl(cartUrl).build();
        this.product = builder.clone().requestFactory(factory).baseUrl(productUrl).build();
        this.payment = builder.clone().requestFactory(factory).baseUrl(paymentUrl).build();
    }

    public Cart getCart(long userId, String requestId) {
        return cart.get().uri("/api/cart")
                .header("X-User-Id", String.valueOf(userId))
                .header("X-Request-Id", requestId)
                .retrieve().body(Cart.class);
    }

    public void clearCart(long userId, String requestId) {
        cart.delete().uri("/api/cart")
                .header("X-User-Id", String.valueOf(userId))
                .header("X-Request-Id", requestId)
                .retrieve().toBodilessEntity();
    }

    public Product getProduct(String id, String requestId) {
        return product.get().uri("/api/products/{id}", id)
                .header("X-Request-Id", requestId)
                .retrieve().body(Product.class);
    }

    public ChargeResult charge(ChargeRequest req, String requestId) {
        return payment.post().uri("/internal/payments/charge")
                .header("X-Request-Id", requestId)
                .body(req)
                .retrieve().body(ChargeResult.class);
    }
}
