package tech.konka.minishop.gateway;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.gateway.route.RouteLocator;
import org.springframework.cloud.gateway.route.builder.RouteLocatorBuilder;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * Which URL path goes to which backend service.
 * The service addresses come from environment variables (docker-compose.yml), so the same image
 * works on Docker, kind or a real cluster: only the URLs change.
 *
 * Note: /internal/** (e.g. the payment charge endpoint) has no route here, so it can never be
 * called from the browser; only other services inside the network reach it.
 */
@Configuration
public class RoutesConfig {

    @Bean
    RouteLocator routes(RouteLocatorBuilder builder,
                        @Value("${services.user}") String userService,
                        @Value("${services.product}") String productService,
                        @Value("${services.cart}") String cartService,
                        @Value("${services.order}") String orderService,
                        @Value("${services.payment}") String paymentService) {
        return builder.routes()
                .route("user-service",    r -> r.path("/api/auth/**").uri(userService))
                .route("product-service", r -> r.path("/api/products/**").uri(productService))
                .route("cart-service",    r -> r.path("/api/cart/**").uri(cartService))
                .route("order-service",   r -> r.path("/api/orders/**").uri(orderService))
                .route("payment-service", r -> r.path("/api/locations/**").uri(paymentService))
                .build();
    }
}
