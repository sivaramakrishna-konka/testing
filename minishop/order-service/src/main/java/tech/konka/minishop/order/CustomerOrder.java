package tech.konka.minishop.order;

import jakarta.persistence.CascadeType;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.OneToMany;
import jakarta.persistence.Table;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;

/**
 * One order (Postgres table "orders"; "order" itself is a reserved SQL word).
 * Status: PENDING_PAYMENT -> PAID, or PENDING_PAYMENT -> PAYMENT_FAILED.
 * Only the card brand and last 4 digits are kept, never the card number or CVV.
 */
@Entity
@Table(name = "orders")
public class CustomerOrder {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "user_id", nullable = false) private Long userId;
    @Column(name = "user_email", nullable = false) private String userEmail;
    @Column(nullable = false) private String status;
    @Column(nullable = false) private BigDecimal total;
    @Column(nullable = false) private String currency = "INR";

    @Column(name = "ship_name") private String shipName;
    @Column(name = "ship_phone") private String shipPhone;
    @Column(name = "ship_line1") private String shipLine1;
    @Column(name = "ship_line2") private String shipLine2;
    @Column(name = "ship_place") private String shipPlace;
    @Column(name = "ship_city") private String shipCity;
    @Column(name = "ship_state") private String shipState;
    @Column(name = "ship_pincode") private String shipPincode;
    @Column(name = "ship_country") private String shipCountry;

    @Column(name = "payment_txn") private String paymentTxn;
    @Column(name = "card_brand") private String cardBrand;
    @Column(name = "card_last4") private String cardLast4;
    @Column(name = "failure_reason") private String failureReason;

    @Column(name = "created_at", nullable = false) private Instant createdAt = Instant.now();

    @OneToMany(cascade = CascadeType.ALL, orphanRemoval = true)
    @JoinColumn(name = "order_id", nullable = false)
    private List<OrderItem> items = new ArrayList<>();

    protected CustomerOrder() {
    }

    public CustomerOrder(Long userId, String userEmail, OrderController.Address a) {
        this.userId = userId;
        this.userEmail = userEmail;
        this.status = "PENDING_PAYMENT";
        this.total = BigDecimal.ZERO;
        this.shipName = a.fullName();
        this.shipPhone = a.phone();
        this.shipLine1 = a.line1();
        this.shipLine2 = a.line2();
        this.shipPlace = a.place();
        this.shipCity = a.city();
        this.shipState = a.state();
        this.shipPincode = a.pincode();
        this.shipCountry = a.country();
    }

    public void addItem(OrderItem item) {
        items.add(item);
        total = total.add(item.getPrice().multiply(BigDecimal.valueOf(item.getQty())));
    }

    public void markPaid(String txn, String brand, String last4) {
        status = "PAID";
        paymentTxn = txn;
        cardBrand = brand;
        cardLast4 = last4;
        failureReason = null;
    }

    public void markFailed(String reason, String brand, String last4) {
        status = "PAYMENT_FAILED";
        failureReason = reason;
        cardBrand = brand;
        cardLast4 = last4;
    }

    public Long getId() { return id; }
    public Long getUserId() { return userId; }
    public String getUserEmail() { return userEmail; }
    public String getStatus() { return status; }
    public BigDecimal getTotal() { return total; }
    public String getCurrency() { return currency; }
    public String getShipName() { return shipName; }
    public String getShipPhone() { return shipPhone; }
    public String getShipLine1() { return shipLine1; }
    public String getShipLine2() { return shipLine2; }
    public String getShipPlace() { return shipPlace; }
    public String getShipCity() { return shipCity; }
    public String getShipState() { return shipState; }
    public String getShipPincode() { return shipPincode; }
    public String getShipCountry() { return shipCountry; }
    public String getPaymentTxn() { return paymentTxn; }
    public String getCardBrand() { return cardBrand; }
    public String getCardLast4() { return cardLast4; }
    public String getFailureReason() { return failureReason; }
    public Instant getCreatedAt() { return createdAt; }
    public List<OrderItem> getItems() { return items; }
}
