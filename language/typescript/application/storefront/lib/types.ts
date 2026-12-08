export type Role = "analyst" | "reviewer";

export interface Identity {
  userId: string;
  tenant: string;
  role: Role;
}

export interface Product {
  id: string;
  tenant: string;
  name: string;
  description: string;
  priceCents: number;
}

export interface CartItem {
  productId: string;
  quantity: number;
}

export interface DraftLine {
  productId: string;
  name: string;
  quantity: number;
  unitPriceCents: number;
  totalCents: number;
}

export type DraftStatus = "pending" | "approved" | "rejected";

export interface Draft {
  id: string;
  tenant: string;
  customerEmail: string;
  items: DraftLine[];
  totalCents: number;
  status: DraftStatus;
  reviewOnly: true;
  createdBy: string;
  createdAt: string;
  reviewedBy?: string;
  reviewedAt?: string;
  reviewNote?: string;
}

export type AuditAction = "created" | "approved" | "rejected";

export interface Audit {
  id: string;
  tenant: string;
  draftId: string;
  action: AuditAction;
  actor: string;
  at: string;
  note?: string;
}

export interface ReviewKey {
  draftId: string;
  decision: "approved" | "rejected";
}

export interface StoreData {
  drafts: Draft[];
  audits: Audit[];
  createKeys: Record<string, string>;
  reviewKeys: Record<string, ReviewKey>;
}

export interface Effects {
  checkout: number;
}

export interface TraceEntry {
  type: string;
  data?: unknown;
}
