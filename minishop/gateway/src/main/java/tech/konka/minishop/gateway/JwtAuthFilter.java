package tech.konka.minishop.gateway;

import io.jsonwebtoken.Claims;
import io.jsonwebtoken.JwtException;
import io.jsonwebtoken.Jwts;
import io.jsonwebtoken.security.Keys;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.core.Ordered;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.server.reactive.ServerHttpRequest;
import org.springframework.http.server.reactive.ServerHttpResponse;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;

/**
 * Authentication happens once, here at the gateway:
 *   1. remove any X-User-* headers the caller sent (nobody may pretend to be another user)
 *   2. public paths (login, sign up, browsing products, pincode lookup) pass straight through
 *   3. everything else needs "Authorization: Bearer <JWT>"; the token is verified with JWT_SECRET
 *   4. the user's id, email and name are passed to the backend as X-User-Id / X-User-Email / X-User-Name
 * The backend services trust those headers, because only the gateway can reach them.
 */
@Component
public class JwtAuthFilter implements GlobalFilter, Ordered {

    private static final Logger log = LoggerFactory.getLogger(JwtAuthFilter.class);

    private final SecretKey key;

    public JwtAuthFilter(@Value("${jwt.secret}") String secret) {
        this.key = Keys.hmacShaKeyFor(secret.getBytes(StandardCharsets.UTF_8));
    }

    static boolean isPublic(HttpMethod method, String path) {
        if (path.equals("/api/auth/login") || path.equals("/api/auth/signup")) return true;
        if (path.startsWith("/api/products") && HttpMethod.GET.equals(method)) return true;
        if (path.startsWith("/api/locations")) return true;
        return false;
    }

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        ServerHttpRequest request = exchange.getRequest();
        String path = request.getURI().getPath();

        ServerHttpRequest.Builder forwarded = request.mutate().headers(h -> {
            h.remove("X-User-Id");
            h.remove("X-User-Email");
            h.remove("X-User-Name");
        });

        if (isPublic(request.getMethod(), path)) {
            return chain.filter(exchange.mutate().request(forwarded.build()).build());
        }

        String auth = request.getHeaders().getFirst(HttpHeaders.AUTHORIZATION);
        if (auth == null || !auth.startsWith("Bearer ")) {
            return reject(exchange, "login required");
        }

        Claims claims;
        try {
            claims = Jwts.parser().verifyWith(key).build()
                    .parseSignedClaims(auth.substring(7))
                    .getPayload();
        } catch (JwtException | IllegalArgumentException e) {
            log.info("rejected token on {}: {}", path, e.getMessage());
            return reject(exchange, "invalid or expired token");
        }

        forwarded.header("X-User-Id", claims.getSubject())
                 .header("X-User-Email", String.valueOf(claims.get("email")))
                 .header("X-User-Name", String.valueOf(claims.get("name")));
        return chain.filter(exchange.mutate().request(forwarded.build()).build());
    }

    private Mono<Void> reject(ServerWebExchange exchange, String message) {
        ServerHttpResponse response = exchange.getResponse();
        response.setStatusCode(HttpStatus.UNAUTHORIZED);
        response.getHeaders().setContentType(MediaType.APPLICATION_JSON);
        byte[] body = ("{\"error\":\"" + message + "\"}").getBytes(StandardCharsets.UTF_8);
        return response.writeWith(Mono.just(response.bufferFactory().wrap(body)));
    }

    @Override
    public int getOrder() {
        return -100; // run before the routing filters
    }
}
