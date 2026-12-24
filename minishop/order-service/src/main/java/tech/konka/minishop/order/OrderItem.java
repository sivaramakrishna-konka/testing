package tech.konka.minishop.order;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

import java.math.BigDecimal;

/**
 * One line of an order. Name and price are copied at checkout time, so the order history
 * stays correct even if the product's price changes later.
 */
@Entity
@Table(name = "order_items")
public class OrderItem {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "product_id", nullable = false) private String productId;
    @Column(nullable = false) private String name;
    private String image;
    @Column(nullable = false) private BigDecimal price;
    @Column(nullable = false) private int qty;

    protected OrderItem() {
    }

    public OrderItem(String productId, String name, String image, BigDecimal price, int qty) {
        this.productId = productId;
        this.name = name;
        this.image = image;
        this.price = price;
        this.qty = qty;
    }

    public Long getId() { return id; }
    public String getProductId() { return productId; }
    public String getName() { return name; }
    public String getImage() { return image; }
    public BigDecimal getPrice() { return price; }
    public int getQty() { return qty; }
}
