"""Invoice helpers."""


def invoice_label(invoice_id):
    return f"INV-{invoice_id:08d}"


def calculate_total(items, tax_rate, discount):
    subtotal = 0
    for item in items:
        price = item["price"]
        quantity = item["quantity"]
        subtotal += price * quantity
    if discount > 0:
        subtotal = subtotal - (subtotal * discount / 100)
    tax = subtotal * tax_rate / 100
    total = subtotal + tax
    if total < 0:
        total = 0
    return round(total, 2)


def format_summary(name, items, total):
    lines = [f"Summary for {name}"]
    for item in items:
        lines.append(f"- {item['name']} x{item['quantity']} @ {item['price']}")
    lines.append(f"Total: {total}")
    return "\n".join(lines)
