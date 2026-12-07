package com.axisvela.desk;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;

@RestController
@RequestMapping("/drafts")
public class DeskController {
    public record Identity(String name, String tenant, boolean reviewer) {}
    public record DraftRequest(@NotBlank @Size(max=80) String ticket_id, @NotBlank @Size(max=2000) String prompt) {}
    public record ReviewRequest(@NotBlank String decision) {}

    private final DeskAgent agent;
    private final DeskStore store;
    private final Map<String, Identity> identities = new HashMap<>();

    public DeskController(DeskAgent agent, DeskStore store,
                          @Value("${desk.analyst-token}") String analyst,
                          @Value("${desk.reviewer-token}") String reviewer,
                          @Value("${desk.other-token}") String other) {
        this.agent = agent;
        this.store = store;
        add(analyst, new Identity("analyst", "acme", false));
        add(reviewer, new Identity("reviewer", "acme", true));
        add(other, new Identity("other", "beta", false));
    }

    private void add(String token, Identity identity) {
        if (token.isEmpty()) return;
        if (token.length() < 32 || identities.putIfAbsent(token, identity) != null) {
            throw new IllegalArgumentException("demo tokens must be distinct and at least 32 characters");
        }
    }

    private Identity authenticate(String header) {
        if (header != null && header.startsWith("Bearer ")) {
            byte[] supplied = header.substring(7).getBytes(StandardCharsets.UTF_8);
            for (var entry : identities.entrySet()) {
                if (MessageDigest.isEqual(supplied, entry.getKey().getBytes(StandardCharsets.UTF_8))) {
                    return entry.getValue();
                }
            }
        }
        throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
    }

    @GetMapping
    public Object list(@RequestHeader(value="Authorization", required=false) String auth) {
        return Map.of("drafts", store.list(authenticate(auth).tenant()), "executions", 0);
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public Object create(@RequestHeader(value="Authorization", required=false) String auth,
                         @RequestHeader(value="Idempotency-Key", required=false) String idempotencyKey,
                         @Valid @RequestBody DraftRequest request) {
        Identity identity = authenticate(auth);
        if (idempotencyKey != null && (idempotencyKey.isBlank() || idempotencyKey.length() > 120)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "invalid idempotency key");
        }
        Map<String, Object> existing = store.findByKey(identity.tenant(), idempotencyKey);
        if (existing != null) {
            return body(existing.get("id"), existing.get("state"), List.of(), true);
        }
        try {
            var proposal = agent.propose(identity.tenant(), request.ticket_id(), request.prompt());
            var result = store.create(identity, request.ticket_id(), proposal, idempotencyKey);
            return body(result.id(), "pending", proposal.trace(), result.replayed());
        } catch (IllegalArgumentException error) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "invalid ticket or model output");
        } catch (Exception error) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY, "agent failed");
        }
    }

    @PostMapping("/{id}/review")
    public Object review(@RequestHeader(value="Authorization", required=false) String auth,
                         @PathVariable String id,
                         @Valid @RequestBody ReviewRequest request) {
        boolean replayed = store.review(authenticate(auth), id, request.decision());
        return body(id, request.decision(), List.of(), replayed);
    }

    private static Map<String, Object> body(Object id, Object state, Object trace, boolean replayed) {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("id", id);
        out.put("state", state);
        out.put("trace", trace);
        out.put("executions", 0);
        out.put("replayed", replayed);
        return out;
    }
}
