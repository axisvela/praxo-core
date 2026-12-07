package com.axisvela.desk;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.http.HttpStatus;

import java.util.*;

@Service
public class DeskStore {
    private final JdbcTemplate jdbc;
    public DeskStore(JdbcTemplate jdbc) { this.jdbc = jdbc; }

    @Transactional
    public String create(DeskController.Identity identity, String ticket, DeskAgent.Proposal proposal) {
        String id = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO desk_draft VALUES (?, ?, ?, ?, ?, 'pending')",
                id, identity.tenant(), identity.name(), ticket, proposal.text());
        audit(id, identity.name(), "created");
        return id;
    }

    public List<Map<String, Object>> list(String tenant) {
        return jdbc.query("SELECT * FROM desk_draft WHERE tenant=? ORDER BY id", (row, index) -> Map.of(
                "id", row.getString("id"), "ticket_id", row.getString("ticket"),
                "proposal", row.getString("proposal"), "state", row.getString("state")), tenant);
    }

    @Transactional
    public void review(DeskController.Identity identity, String id, String decision) {
        if (!identity.reviewer()) throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        if (!Set.of("approved", "rejected").contains(decision)) throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        int updated = jdbc.update("UPDATE desk_draft SET state=? WHERE id=? AND tenant=? AND author<>? AND state='pending'",
                decision, id, identity.tenant(), identity.name());
        if (updated != 1) throw new ResponseStatusException(HttpStatus.CONFLICT);
        audit(id, identity.name(), decision);
    }

    private void audit(String id, String actor, String action) {
        jdbc.update("INSERT INTO desk_audit VALUES (?, ?, ?, ?)", UUID.randomUUID().toString(), id, actor, action);
    }
}
