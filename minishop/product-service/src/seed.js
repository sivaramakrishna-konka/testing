// Demo catalogue: 64 products in 8 categories.
// SEED_VERSION: bump it when you change this list; at startup product-service sees the new version
// and replaces the products in MongoDB (otherwise it leaves existing data alone).
const SEED_VERSION = 2;

// p(name, brand, price, mrp, rating, stock, image, description, tags, attributes)
const p = (name, brand, price, mrp, rating, stock, image, description, tags = [], attributes = {}) =>
  ({ name, brand, price, mrp, rating, stock, image, description, tags, attributes });

const catalogue = {
  Electronics: [
    p("Wireless Earbuds Pro", "Sonora", 2499, 3999, 4.4, 80, "🎧", "Active noise cancelling earbuds with 30-hour battery and fast charging.", ["audio", "bluetooth", "earphones"], { batteryHours: 30, bluetooth: "5.3" }),
    p("Smartwatch Fit 2", "Pulse", 3999, 5999, 4.2, 45, "⌚", "Heart-rate, SpO2 and sleep tracking with 10-day battery.", ["wearable", "fitness", "watch"], { displayInch: 1.8, waterproof: "5ATM" }),
    p("Bluetooth Speaker Mini", "Sonora", 1299, 1999, 4.3, 120, "🔊", "Pocket speaker with deep bass, IPX7 waterproof.", ["audio", "speaker", "bluetooth"], { watts: 10 }),
    p("Power Bank 20000mAh", "VoltX", 1599, 2499, 4.5, 150, "🔋", "Charges two phones at once, 22.5W fast charging.", ["charger", "battery", "mobile accessories"], { capacityMah: 20000 }),
    p("Mechanical Keyboard", "KeyCraft", 3499, 4999, 4.6, 35, "⌨️", "Hot-swappable switches, RGB backlight, USB-C.", ["computer", "keyboard", "gaming"], { switches: "brown", layout: "TKL" }),
    p("Wireless Mouse", "KeyCraft", 699, 999, 4.1, 200, "🖱️", "Silent clicks, 2.4 GHz receiver, 18-month battery.", ["computer", "mouse"], { dpi: 1600 }),
    p("USB-C Hub 7-in-1", "VoltX", 1899, 2999, 4.2, 60, "🔌", "HDMI 4K, 3x USB-A, SD card, 100W pass-through charging.", ["computer", "adapter", "laptop"], { ports: 7 }),
    p("HD Webcam 1080p", "Lumen", 1999, 2999, 4.0, 40, "📷", "Full HD webcam with dual microphones for video calls.", ["computer", "camera", "work from home"], { resolution: "1080p" }),
  ],
  Fashion: [
    p("Cotton Crew T-Shirt", "Urban Thread", 499, 799, 4.3, 300, "👕", "100% combed cotton, regular fit, everyday wear.", ["men", "tshirt", "casual"], { sizes: ["S", "M", "L", "XL"], colour: "navy" }),
    p("Slim Fit Jeans", "Denim Co", 1499, 2499, 4.2, 120, "👖", "Stretch denim, mid-rise, slim fit.", ["men", "jeans", "denim"], { sizes: [30, 32, 34, 36], colour: "indigo" }),
    p("Floral Summer Dress", "Bloom", 1299, 1999, 4.4, 70, "👗", "Light rayon midi dress with floral print.", ["women", "dress", "summer"], { sizes: ["XS", "S", "M", "L"] }),
    p("Hooded Sweatshirt", "Urban Thread", 1199, 1799, 4.5, 90, "🧥", "Fleece-lined hoodie with kangaroo pocket.", ["unisex", "hoodie", "winter"], { sizes: ["S", "M", "L", "XL"], colour: "grey" }),
    p("Silk Saree", "Kanchi Looms", 4999, 7999, 4.7, 25, "🥻", "Handwoven silk saree with zari border.", ["women", "ethnic", "saree", "festive"], { lengthM: 6.3 }),
    p("Kurta Set", "Kanchi Looms", 1799, 2799, 4.3, 60, "👘", "Cotton kurta with pyjama, festive wear.", ["men", "ethnic", "kurta", "festive"], { sizes: ["S", "M", "L", "XL"] }),
    p("Baseball Cap", "Urban Thread", 399, 599, 4.0, 150, "🧢", "Adjustable cotton cap with curved brim.", ["unisex", "cap", "accessories"], { colour: "black" }),
    p("Leather Wallet", "Hide & Co", 899, 1499, 4.4, 110, "👛", "Genuine leather bifold wallet with RFID protection.", ["men", "wallet", "accessories", "leather"], { cardSlots: 8 }),
  ],
  Footwear: [
    p("Running Shoes Aero", "Stride", 2999, 4499, 4.5, 75, "👟", "Lightweight mesh running shoes with cushioned sole.", ["sports", "running", "shoes"], { sizes: [6, 7, 8, 9, 10, 11] }),
    p("Leather Formal Shoes", "Hide & Co", 2499, 3999, 4.2, 40, "👞", "Classic oxford shoes in genuine leather.", ["men", "formal", "office", "leather"], { sizes: [7, 8, 9, 10] }),
    p("Hiking Boots", "TrailPeak", 3999, 5999, 4.6, 30, "🥾", "Waterproof ankle boots with grippy outsole.", ["outdoor", "trekking", "boots"], { sizes: [7, 8, 9, 10, 11] }),
    p("Flip Flops", "Stride", 299, 499, 3.9, 400, "🩴", "Soft rubber flip flops for everyday use.", ["casual", "slippers", "summer"], { sizes: [6, 7, 8, 9, 10] }),
    p("Block Heel Sandals", "Bloom", 1499, 2299, 4.1, 55, "👡", "Comfortable block heels with ankle strap.", ["women", "sandals", "party"], { sizes: [4, 5, 6, 7, 8] }),
    p("Canvas Sneakers", "Urban Thread", 1199, 1799, 4.3, 140, "👟", "Classic low-top canvas sneakers.", ["casual", "sneakers", "unisex"], { sizes: [6, 7, 8, 9, 10] }),
    p("Kids School Shoes", "Stride", 799, 1199, 4.2, 90, "👞", "Durable black school shoes with velcro strap.", ["kids", "school", "shoes"], { sizes: [10, 11, 12, 13, 1, 2] }),
    p("Ankle Boots", "Bloom", 2799, 3999, 4.4, 35, "👢", "Faux-suede ankle boots with side zip.", ["women", "boots", "winter"], { sizes: [4, 5, 6, 7, 8] }),
  ],
  "Home & Kitchen": [
    p("Non-Stick Frying Pan", "ChefMate", 899, 1499, 4.3, 100, "🍳", "24 cm granite-coated pan, induction friendly.", ["cookware", "kitchen", "pan"], { diameterCm: 24 }),
    p("Pressure Cooker 5L", "ChefMate", 1999, 2899, 4.6, 70, "🥘", "Stainless steel pressure cooker with safety valve.", ["cookware", "kitchen", "cooker"], { litres: 5 }),
    p("Steel Water Bottle", "AquaPure", 349, 599, 4.4, 250, "🍶", "Insulated bottle, keeps water cold for 24 hours.", ["kitchen", "bottle", "travel"], { capacityMl: 750 }),
    p("Ceramic Coffee Mug", "Hearth", 199, 349, 4.2, 300, "☕", "350 ml glossy ceramic mug, microwave safe.", ["kitchen", "mug", "coffee"], { capacityMl: 350 }),
    p("LED Desk Lamp", "Lumen", 899, 1399, 4.3, 60, "💡", "Dimmable LED lamp with 3 colour modes.", ["home", "lamp", "study"], { watts: 9 }),
    p("Cotton Bedsheet Set", "Hearth", 1299, 1999, 4.4, 85, "🛏️", "Double bedsheet with 2 pillow covers, 300 thread count.", ["home", "bedding", "bedroom"], { size: "double" }),
    p("Mixer Grinder 750W", "ChefMate", 3499, 4999, 4.5, 40, "🌀", "3 jars, 750W motor, for chutneys and batters.", ["kitchen", "appliance", "mixer"], { watts: 750, jars: 3 }),
    p("Indoor Plant Pot Set", "GreenNest", 699, 999, 4.1, 75, "🪴", "Set of 3 ceramic pots with drainage trays.", ["home", "garden", "decor", "plants"], { count: 3 }),
  ],
  Books: [
    p("The Art of Clean Code", "Pagewise", 599, 799, 4.6, 120, "📘", "Practical habits for writing readable, maintainable code.", ["programming", "software", "nonfiction"], { pages: 320, language: "English" }),
    p("Kubernetes in Practice", "Pagewise", 899, 1199, 4.7, 80, "📗", "Run and operate containers in production clusters.", ["devops", "kubernetes", "cloud", "programming"], { pages: 450 }),
    p("Mystery at Marine Drive", "Inkwell", 349, 499, 4.2, 150, "📕", "A detective thriller set in monsoon Mumbai.", ["fiction", "thriller", "mystery"], { pages: 280 }),
    p("Indian Cooking Made Easy", "Inkwell", 499, 699, 4.5, 90, "📙", "100 home-style recipes from every region of India.", ["cooking", "recipes", "nonfiction"], { pages: 240 }),
    p("Mindful Money", "Pagewise", 399, 599, 4.3, 110, "📒", "Simple personal finance: saving, investing, budgeting.", ["finance", "self help", "nonfiction"], { pages: 210 }),
    p("Stories for Little Ones", "Inkwell", 299, 399, 4.8, 200, "📚", "Illustrated bedtime stories for ages 3 to 7.", ["kids", "children", "stories"], { pages: 96 }),
    p("Learn Python in 30 Days", "Pagewise", 549, 799, 4.4, 130, "📓", "Hands-on exercises from basics to small projects.", ["programming", "python", "beginner"], { pages: 360 }),
    p("Notebook Pack (3)", "Inkwell", 249, 349, 4.1, 300, "🗒️", "Three ruled A5 notebooks, 200 pages each.", ["stationery", "notebook", "school"], { pages: 200, count: 3 }),
  ],
  "Sports & Fitness": [
    p("Yoga Mat 6mm", "FlexFit", 799, 1299, 4.4, 140, "🧘", "Anti-slip TPE yoga mat with carry strap.", ["yoga", "fitness", "mat"], { thicknessMm: 6 }),
    p("Adjustable Dumbbells 10kg", "IronCore", 2499, 3499, 4.5, 50, "🏋️", "Pair of adjustable dumbbells, 2 to 10 kg each.", ["gym", "weights", "fitness"], { maxKg: 10 }),
    p("Cricket Bat English Willow", "Boundary", 3999, 5499, 4.6, 30, "🏏", "Grade 2 English willow bat, short handle.", ["cricket", "bat", "outdoor"], { weightG: 1180 }),
    p("Football Size 5", "Boundary", 699, 999, 4.2, 120, "⚽", "Machine-stitched match football.", ["football", "outdoor", "ball"], { size: 5 }),
    p("Badminton Racket Pair", "Shuttle", 1199, 1699, 4.3, 70, "🏸", "Two lightweight aluminium rackets with cover.", ["badminton", "racket", "outdoor"], { count: 2 }),
    p("Skipping Rope", "FlexFit", 249, 399, 4.1, 250, "🪢", "Adjustable speed rope with ball bearings.", ["fitness", "cardio", "home workout"], {}),
    p("Cycling Helmet", "TrailPeak", 1499, 2199, 4.4, 45, "⛑️", "Lightweight ventilated helmet with adjustable fit.", ["cycling", "safety", "outdoor"], { sizes: ["M", "L"] }),
    p("Gym Backpack", "IronCore", 1299, 1899, 4.3, 80, "🎒", "25 L backpack with shoe compartment and bottle pocket.", ["gym", "bag", "travel"], { litres: 25 }),
  ],
  "Beauty & Personal Care": [
    p("Vitamin C Face Serum", "Glow Lab", 599, 899, 4.3, 160, "🧴", "Brightening serum with 10% vitamin C.", ["skincare", "face", "serum"], { ml: 30 }),
    p("Sunscreen SPF 50", "Glow Lab", 449, 649, 4.5, 180, "☀️", "Lightweight, non-greasy sunscreen, PA++++.", ["skincare", "sunscreen", "summer"], { ml: 50 }),
    p("Herbal Shampoo", "Ayur Roots", 299, 399, 4.2, 220, "🧴", "Sulphate-free shampoo with amla and bhringraj.", ["haircare", "shampoo", "herbal"], { ml: 340 }),
    p("Beard Grooming Kit", "Gentleman", 899, 1299, 4.4, 75, "🧔", "Beard oil, balm, comb and scissors in a gift box.", ["men", "grooming", "beard", "gift"], {}),
    p("Electric Trimmer", "Gentleman", 1499, 2199, 4.3, 60, "🪒", "Cordless trimmer with 20 length settings, 90-min runtime.", ["men", "grooming", "trimmer", "electronics"], { runtimeMin: 90 }),
    p("Perfume Eau de Parfum", "Aroma", 1299, 1999, 4.1, 50, "🌸", "Long-lasting floral fragrance, 100 ml.", ["fragrance", "perfume", "gift"], { ml: 100 }),
    p("Lip Balm Pack", "Glow Lab", 199, 299, 4.0, 300, "💄", "Pack of 3 tinted lip balms with shea butter.", ["lips", "makeup", "skincare"], { count: 3 }),
    p("Aloe Vera Gel", "Ayur Roots", 249, 349, 4.4, 200, "🌿", "99% pure aloe vera gel for skin and hair.", ["skincare", "herbal", "haircare"], { ml: 300 }),
  ],
  "Toys & Games": [
    p("Building Blocks 500pc", "BrickWorld", 1499, 2299, 4.7, 60, "🧱", "500 colourful interlocking blocks for ages 6+.", ["kids", "construction", "creative"], { pieces: 500 }),
    p("Remote Control Car", "Zoomies", 1999, 2999, 4.3, 40, "🏎️", "Rechargeable 1:16 off-road RC car, 20 km/h.", ["kids", "rc", "outdoor"], { scale: "1:16" }),
    p("Chess Set Wooden", "Gambit", 899, 1299, 4.6, 70, "♟️", "Folding wooden chess board with hand-carved pieces.", ["board game", "strategy", "family"], {}),
    p("Jigsaw Puzzle 1000pc", "Gambit", 699, 999, 4.4, 55, "🧩", "1000-piece puzzle of the Taj Mahal at sunset.", ["puzzle", "family", "adults"], { pieces: 1000 }),
    p("Plush Teddy Bear", "Cuddles", 599, 899, 4.8, 100, "🧸", "Soft 40 cm teddy bear, safe for all ages.", ["kids", "soft toy", "gift"], { heightCm: 40 }),
    p("Card Game Uno-style", "Gambit", 249, 349, 4.5, 200, "🃏", "Fast colour-matching card game for 2 to 10 players.", ["card game", "family", "party"], {}),
    p("Science Kit for Kids", "BrickWorld", 1199, 1699, 4.5, 45, "🔬", "30 safe experiments with a lab guide, ages 8+.", ["kids", "educational", "stem"], { experiments: 30 }),
    p("Kite with Manja", "Zoomies", 199, 299, 4.0, 180, "🪁", "Paper kite set with 500 m cotton thread, for Sankranti.", ["outdoor", "festive", "kids"], {}),
  ],
};

const products = Object.entries(catalogue).flatMap(([category, items]) =>
  items.map((item) => ({ ...item, category })));

module.exports = { SEED_VERSION, products };
