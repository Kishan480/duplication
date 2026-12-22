export function wishlistTitle(user) {
  return `${user}'s wishlist`;
}

export function summarize(entries, currency) {
  const rows = [];
  let count = 0;
  let sum = 0;
  for (const entry of entries) {
    const line = entry.price * entry.qty;
    sum += line;
    count += entry.qty;
    rows.push({ name: entry.name, qty: entry.qty, line });
  }
  const average = count > 0 ? sum / count : 0;
  return {
    currency,
    count,
    sum: Number(sum.toFixed(2)),
    average: Number(average.toFixed(2)),
    rows,
  };
}
