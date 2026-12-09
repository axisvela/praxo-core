import assert from "node:assert/strict";
import { runChat } from "../chatbot.mjs";

const success = await runChat();
assert.equal(success.error, null);
assert.equal(success.reads, 1);
assert.equal(success.drafts, 1);
const report = JSON.parse(success.output);
assert.equal(report.reply.status, "draft_only");
assert.equal(report.reply.review_required, true);
assert.equal(report.messages_sent, 0);

const denied = await runChat({ ticket: "ticket-200" });
assert.equal(denied.error, "AGENT_POLICY_DENIED");
assert.equal(denied.reads, 0);
assert.equal(denied.drafts, 0);

const send = await runChat({ mode: "send" });
assert.ok(send.error);
assert.equal(send.reads, 0);
assert.equal(send.drafts, 0);

const failed = await runChat({ fail: true });
assert.ok(failed.error);
assert.equal(failed.reads, 1);
assert.equal(failed.drafts, 0);

console.log("JavaScript support chatbot reference application: passed");

