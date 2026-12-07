package com.axisvela.desk;

import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.util.*;

@Service
public class DeskStore {
    public record CreateResult(String id, boolean replayed) {}

    private final JdbcTemplate jdbc;

    public DeskStore(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public Map<String, Object> findByKey(String tenant, String key) {
        if (key == null || key.isBlank()) return null;
        List<Map<String, Object>> rows = jdbc.query(
                "SELECT id, state FROM desk_draft WHERE tenant=? AND idempotency_key=?",
                (row, index) -> Map.of("id", row.getString("id"), "state", row.getString("state")),
                tenant, key);
        return rows.isEmpty() ? null : rows.get(0);
    }

    @Transactional
    public CreateResult create(DeskController.Identity identity, String ticket,
                               DeskAgent.Proposal proposal, String idempotencyKey) {
        Map<String, Object> existing = findByKey(identity.tenant(), idempotencyKey);
        if (existing != null) return new CreateResult((String) existing.get("id"), true);
        String id = UUID.randomUUID().toString();
        try {
            jdbc.update("INSERT INTO desk_draft "
                            + "(id, tenant, author, ticket, proposal, state, idempotency_key) "
                            + "VALUES (?, ?, ?, ?, ?, 'pending', ?)",
                    id, identity.tenant(), identity.name(), ticket, proposal.text(), emptyToNull(idempotencyKey));
        } catch (DuplicateKeyException error) {
            Map<String, Object> raced = findByKey(identity.tenant(), idempotencyKey);
            if (raced == null) throw error;
            return new CreateResult((String) raced.get("id"), true);
        }
        audit(id, identity.name(), "created");
        return new CreateResult(id, false);
    }

    public List<Map<String, Object>> list(String tenant) {
        return jdbc.query("SELECT * FROM desk_draft WHERE tenant=? ORDER BY id", (row, index) -> Map.of(
                "id", row.getString("id"), "ticket_id", row.getString("ticket"),
                "proposal", row.getString("proposal"), "state", row.getString("state")), tenant);
    }

    @Transactional
    public boolean review(DeskController.Identity identity, String id, String decision) {
        if (!identity.reviewer()) throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        if (!Set.of("approved", "rejected").contains(decision)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        }
        int updated = jdbc.update(
                "UPDATE desk_draft SET state=? WHERE id=? AND tenant=? AND author<>? AND state='pending'",
                decision, id, identity.tenant(), identity.name());
        if (updated == 1) {
            audit(id, identity.name(), decision);
            return false;
        }
        Map<String, Object> row = draftRow(identity.tenant(), id);
        if (row == null || identity.name().equals(row.get("author"))) {
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        if (decision.equals(row.get("state"))) return true;
        throw new ResponseStatusException(HttpStatus.CONFLICT);
    }

    private Map<String, Object> draftRow(String tenant, String id) {
        List<Map<String, Object>> rows = jdbc.query(
                "SELECT state, author FROM desk_draft WHERE id=? AND tenant=?",
                (row, index) -> Map.of(
                        "state", row.getString("state"),
                        "author", row.getString("author")),
                id, tenant);
        return rows.isEmpty() ? null : rows.get(0);
    }

    private void audit(String id, String actor, String action) {
        jdbc.update("INSERT INTO desk_audit VALUES (?, ?, ?, ?)",
                UUID.randomUUID().toString(), id, actor, action);
    }

    private static String emptyToNull(String value) {
        return value == null || value.isBlank() ? null : value;
    }
}
