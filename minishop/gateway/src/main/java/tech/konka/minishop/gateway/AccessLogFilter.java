package tech.konka.minishop.gateway;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.cloud.gateway.route.Route;
import org.springframework.cloud.gateway.support.ServerWebExchangeUtils;
import org.springframework.core.Ordered;
import org.springframework.http.server.reactive.ServerHttpRequest;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import java.util.UUID;

/**
 * One log line per request: method, path, which service handled it, status, time taken.
 * It also gives every request an X-Request-Id (or keeps the caller's), passed to the backend,
 * so one request can be followed through the logs of several services.
 */
@Component
public class AccessLogFilter implements GlobalFilter, Ordered {

    private static final Logger log = LoggerFactory.getLogger("access");

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        long start = System.currentTimeMillis();
        ServerHttpRequest request = exchange.getRequest();
        String requestId = request.getHeaders().getFirst("X-Request-Id");
        if (requestId == null || requestId.isBlank()) requestId = UUID.randomUUID().toString();
        final String rid = requestId;

        ServerWebExchange withId = exchange.mutate()
                .request(request.mutate().header("X-Request-Id", rid).build())
                .build();
        withId.getResponse().getHeaders().set("X-Request-Id", rid);

        return chain.filter(withId).doFinally(signal -> {
            Route route = withId.getAttribute(ServerWebExchangeUtils.GATEWAY_ROUTE_ATTR);
            var status = withId.getResponse().getStatusCode();
            log.info("method={} path={} service={} status={} ms={} requestId={}",
                    request.getMethod(), request.getURI().getPath(),
                    route != null ? route.getId() : "-",
                    status != null ? status.value() : 0,
                    System.currentTimeMillis() - start, rid);
        });
    }

    @Override
    public int getOrder() {
        return Ordered.HIGHEST_PRECEDENCE; // first in, last out: measures the whole request
    }
}
