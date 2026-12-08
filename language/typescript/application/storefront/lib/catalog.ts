import { HttpError } from "./errors";
import type { CartItem, DraftLine, Product } from "./types";

const PRODUCTS: Product[] = [
  {
    id: "lamp-100",
    tenant: "acme",
    name: "Arc desk lamp",
    description: "Adjustable warm-white desk lamp.",
    priceCents: 4200,
  },
  {
    id: "chair-200",
    tenant: "acme",
    name: "Linen task chair",
    description: "Compact upholstered task chair.",
    priceCents: 18900,
  },
  {
    id: "notebook-300",
    tenant: "acme",
    name: "Recycled notebook",
    description: "A5 recycled-paper notebook.",
    priceCents: 950,
  },
  {
    id: "mug-900",
    tenant: "other",
    name: "Other-tenant mug",
    description: "Fixture product outside the acme catalogue.",
    priceCents: 1200,
  },
];

export function productsFor(tenant: string): Product[] {
  return PRODUCTS.filter((product) => product.tenant === tenant);
}

export function searchProducts(tenant: string, query: string): Product[] {
  const needle = query.trim().toLowerCase();
  return productsFor(tenant).filter((product) => {
    if (!needle) return true;
    return `${product.name} ${product.description}`
      .toLowerCase()
      .includes(needle);
  });
}

export function quoteItems(tenant: string, items: CartItem[]): DraftLine[] {
  if (!Array.isArray(items) || items.length === 0) {
    throw new HttpError(400, "ITEMS_REQUIRED", "at least one cart item is required");
  }
  if (items.length > 20) {
    throw new HttpError(400, "TOO_MANY_ITEMS", "at most 20 cart items are allowed");
  }
  const seen = new Set<string>();
  const lines: DraftLine[] = [];
  for (const item of items) {
    if (!item || typeof item.productId !== "string") {
      throw new HttpError(400, "INVALID_ITEM", "each item requires a productId");
    }
    if (!Number.isInteger(item.quantity) || item.quantity < 1 || item.quantity > 99) {
      throw new HttpError(400, "INVALID_QUANTITY", "quantity must be an integer from 1 to 99");
    }
    if (seen.has(item.productId)) {
      throw new HttpError(400, "DUPLICATE_ITEM", "duplicate productId in cart");
    }
    seen.add(item.productId);
    const product = PRODUCTS.find((candidate) => candidate.id === item.productId);
    if (!product) {
      throw new HttpError(404, "PRODUCT_NOT_FOUND", `unknown product ${item.productId}`);
    }
    if (product.tenant !== tenant) {
      throw new HttpError(403, "TENANT_MISMATCH", "product is outside the caller tenant");
    }
    lines.push({
      productId: product.id,
      name: product.name,
      quantity: item.quantity,
      unitPriceCents: product.priceCents,
      totalCents: product.priceCents * item.quantity,
    });
  }
  return lines;
}

export function totalOf(lines: DraftLine[]): number {
  return lines.reduce((total, line) => total + line.totalCents, 0);
}
