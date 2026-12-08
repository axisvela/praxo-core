"use client";

import { useState } from "react";
import type { FormEvent } from "react";

interface AssistantPayload {
  output?: string;
  replayed?: boolean;
  effects?: { checkout?: number };
  draft?: { id?: string; status?: string; totalCents?: number };
  trace?: unknown[];
  error?: string;
  message?: string;
}

async function post(
  path: string,
  token: string,
  body: Record<string, unknown>,
  idempotencyKey?: string
): Promise<AssistantPayload> {
  const headers: Record<string, string> = {
    "content-type": "application/json",
    authorization: `Bearer ${token}`,
  };
  if (idempotencyKey) {
    headers["idempotency-key"] = idempotencyKey;
  }
  const response = await fetch(path, {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
  return (await response.json()) as AssistantPayload;
}

export function StorefrontClient() {
  const [analystToken, setAnalystToken] = useState("");
  const [reviewerToken, setReviewerToken] = useState("");
  const [prompt, setPrompt] = useState("I need a desk lamp");
  const [customerEmail, setCustomerEmail] = useState("buyer@example.com");
  const [productId, setProductId] = useState("lamp-100");
  const [quantity, setQuantity] = useState(2);
  const [draftId, setDraftId] = useState("");
  const [decision, setDecision] = useState<"approve" | "reject">("approve");
  const [result, setResult] = useState<AssistantPayload | null>(null);
  const [error, setError] = useState("");

  async function submitAssistant(event: FormEvent) {
    event.preventDefault();
    setError("");
    try {
      const payload = await post("/api/assistant", analystToken, {
        prompt,
        customerEmail,
        items: [{ productId, quantity }],
      });
      if (payload.error) {
        setError(`${payload.error}: ${payload.message ?? ""}`);
      }
      setResult(payload);
      if (payload.draft?.id) {
        setDraftId(payload.draft.id);
      }
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "request failed");
    }
  }

  async function submitReview(event: FormEvent) {
    event.preventDefault();
    setError("");
    try {
      const payload = await post("/api/review", reviewerToken, {
        draftId,
        decision,
        note: "Next.js host review",
      });
      if (payload.error) {
        setError(`${payload.error}: ${payload.message ?? ""}`);
      }
      setResult(payload);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "request failed");
    }
  }

  return (
    <div className="grid">
      <section className="panel">
        <h2>Draft order</h2>
        <form onSubmit={submitAssistant}>
          <label>
            Analyst token
            <input
              value={analystToken}
              onChange={(event) => setAnalystToken(event.target.value)}
              placeholder="STOREFRONT_ANALYST_TOKEN"
            />
          </label>
          <label>
            Prompt
            <input value={prompt} onChange={(event) => setPrompt(event.target.value)} />
          </label>
          <label>
            Customer email
            <input
              value={customerEmail}
              onChange={(event) => setCustomerEmail(event.target.value)}
            />
          </label>
          <label>
            Product
            <select value={productId} onChange={(event) => setProductId(event.target.value)}>
              <option value="lamp-100">Arc desk lamp</option>
              <option value="chair-200">Linen task chair</option>
              <option value="notebook-300">Recycled notebook</option>
            </select>
          </label>
          <label>
            Quantity
            <input
              type="number"
              min={1}
              max={99}
              value={quantity}
              onChange={(event) => setQuantity(Number(event.target.value))}
            />
          </label>
          <button type="submit">Create draft</button>
        </form>
      </section>

      <section className="panel">
        <h2>Host review</h2>
        <form onSubmit={submitReview}>
          <label>
            Reviewer token
            <input
              value={reviewerToken}
              onChange={(event) => setReviewerToken(event.target.value)}
              placeholder="STOREFRONT_REVIEWER_TOKEN"
            />
          </label>
          <label>
            Draft ID
            <input value={draftId} onChange={(event) => setDraftId(event.target.value)} />
          </label>
          <label>
            Decision
            <select
              value={decision}
              onChange={(event) => setDecision(event.target.value as "approve" | "reject")}
            >
              <option value="approve">Approve</option>
              <option value="reject">Reject</option>
            </select>
          </label>
          <button type="submit">Submit review</button>
        </form>
      </section>

      <section className="panel wide">
        <h2>Response</h2>
        {error ? <p className="error">{error}</p> : null}
        <pre>{JSON.stringify(result, null, 2)}</pre>
      </section>
    </div>
  );
}
