import { StorefrontClient } from "./storefront-client";

export default function Home() {
  return (
    <main className="page">
      <header>
        <p className="eyebrow">PRAXO-CORE reference application</p>
        <h1>Storefront assistant</h1>
        <p>
          A Next.js BFF that searches a tenant catalogue, quotes a cart, and
          creates a review-only draft order. Checkout and payment remain denied.
        </p>
      </header>
      <StorefrontClient />
      <section className="panel">
        <h2>API</h2>
        <ul>
          <li>
            <code>POST /api/assistant</code>: create a draft order proposal.
          </li>
          <li>
            <code>POST /api/review</code>: approve or reject a pending draft.
          </li>
          <li>
            <code>GET /api/products</code>: list tenant products.
          </li>
          <li>
            <code>GET /api/drafts</code>: list tenant drafts.
          </li>
          <li>
            <code>GET /api/health</code>: health probe.
          </li>
        </ul>
      </section>
    </main>
  );
}
