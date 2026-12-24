package tech.konka.minishop.user;

import io.jsonwebtoken.Jwts;
import io.jsonwebtoken.security.Keys;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.Date;

/**
 * Creates the JWT the browser sends on every request.
 * It is signed with JWT_SECRET (HMAC-SHA256); the gateway checks the signature with the same secret.
 * Contents: sub = user id, plus email and name, and an expiry time.
 */
@Service
public class TokenService {

    private final SecretKey key;
    private final Duration ttl;

    public TokenService(@Value("${jwt.secret}") String secret,
                        @Value("${jwt.ttl-hours:24}") long ttlHours) {
        this.key = Keys.hmacShaKeyFor(secret.getBytes(StandardCharsets.UTF_8));
        this.ttl = Duration.ofHours(ttlHours);
    }

    public String issue(User user) {
        Instant now = Instant.now();
        return Jwts.builder()
                .subject(String.valueOf(user.getId()))
                .claim("email", user.getEmail())
                .claim("name", user.getName())
                .issuedAt(Date.from(now))
                .expiration(Date.from(now.plus(ttl)))
                .signWith(key)
                .compact();
    }
}
