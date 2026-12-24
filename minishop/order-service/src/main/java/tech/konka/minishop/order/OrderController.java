package tech.konka.minishop.order;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;

/**
 *   POST /api/orders       checkout: {address, payment} -> 201 order | 402 declined | 409 stock | 503 service down
 *   GET  /api/orders       my orders, newest first
 *   GET  /api/orders/{id}  one of my orders
 * The user comes from the X-User-* headers that the gateway sets after checking the JWT.
 */
@RestController
@RequestMapping("/api/orders")
public class OrderController {

    public record Address(
            @NotBlank @Size(max = 100) String fullName,
            @NotBlank @Size(max = 20) String phone,
            @NotBlank @Size(max = 200) String line1,
            @Size(max = 200) String line2,
            @Size(max = 100) String place,
            @NotBlank @Size(max = 100) String city,
            @NotBlank @Size(max = 100) String state,
            @NotBlank @Size(max = 12) String pincode,
            @NotBlank @Size(max = 2) String country) {}

    public record Card(@NotBlank String cardNumber, @NotBlank String cardName,
                       @NotBlank String expiry, @NotBlank String cvv) {}

    public record CheckoutRequest(@Valid @NotNull Address address, @Valid @NotNull Card payment) {}

    public record ItemView(String productId, String name, String image, BigDecimal price, int qty) {}

    public record OrderView(Long id, String status, BigDecimal total, String currency, Instant createdAt,
                            Address address, String cardBrand, String cardLast4, String paymentTxn,
                            String failureReason, List<ItemView> items) {
        static OrderView of(CustomerOrder o) {
            return new OrderView(o.getId(), o.getStatus(), o.getTotal(), o.getCurrency(), o.getCreatedAt(),
                    new Address(o.getShipName(), o.getShipPhone(), o.getShipLine1(), o.getShipLine2(), o.getShipPlace(),
                            o.getShipCity(), o.getShipState(), o.getShipPincode(), o.getShipCountry()),
                    o.getCardBrand(), o.getCardLast4(), o.getPaymentTxn(), o.getFailureReason(),
                    o.getItems().stream().map(i -> new ItemView(i.getProductId(), i.getName(), i.getImage(), i.getPrice(), i.getQty())).toList());
        }
    }

    private final OrderService service;

    public OrderController(OrderService service) {
        this.service = service;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public OrderView checkout(@RequestHeader("X-User-Id") long userId,
                              @RequestHeader("X-User-Email") String email,
                              @RequestHeader(value = "X-User-Name", defaultValue = "") String name,
                              @RequestHeader(value = "X-Request-Id", defaultValue = "-") String rid,
                              @Valid @RequestBody CheckoutRequest req) {
        return service.checkout(userId, email, name, req, rid);
    }

    @GetMapping
    public List<OrderView> list(@RequestHeader("X-User-Id") long userId) {
        return service.list(userId);
    }

    @GetMapping("/{id}")
    public OrderView get(@RequestHeader("X-User-Id") long userId, @PathVariable long id) {
        return service.get(userId, id);
    }
}
