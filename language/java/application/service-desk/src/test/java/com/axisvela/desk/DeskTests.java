package com.axisvela.desk;

import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;

class DeskTests {
    private static final String ANALYST = "Bearer " + "a".repeat(32);
    private static final String REVIEWER = "Bearer " + "r".repeat(32);
    private static final String OTHER = "Bearer " + "b".repeat(32);
    private JdbcTemplate jdbc;
    private DeskAgent agent;
    private DeskController controller;

    @BeforeEach
    void setUp() {
        var source = new DriverManagerDataSource("jdbc:h2:mem:desk-" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1");
        jdbc = new JdbcTemplate(source);
        jdbc.execute("CREATE TABLE desk_draft (id VARCHAR(36) PRIMARY KEY, tenant VARCHAR(80) NOT NULL, "
                + "author VARCHAR(80) NOT NULL, ticket VARCHAR(80) NOT NULL, proposal VARCHAR(2000) NOT NULL, "
                + "state VARCHAR(20) NOT NULL)");
        jdbc.execute("CREATE TABLE desk_audit (id VARCHAR(36) PRIMARY KEY, draft_id VARCHAR(36) NOT NULL, "
                + "actor VARCHAR(80) NOT NULL, action VARCHAR(20) NOT NULL)");
        agent = new DeskAgent();
        controller = new DeskController(agent, new DeskStore(jdbc), "a".repeat(32), "r".repeat(32), "b".repeat(32));
    }

    private String draft() {
        Map<?, ?> created = (Map<?, ?>) controller.create(ANALYST,
                new DeskController.DraftRequest("ticket-100", "Help the customer sign in."));
        assertEquals(0, created.get("executions"));
        assertEquals(List.of("read_ticket", "draft_resolution"), created.get("trace"));
        return (String) created.get("id");
    }

    @Test
    void draftReviewAndReplay() {
        String id = draft();
        controller.review(REVIEWER, id, new DeskController.ReviewRequest("approved"));
        assertEquals(409, status(() -> controller.review(REVIEWER, id, new DeskController.ReviewRequest("rejected"))));
        assertEquals("approved", jdbc.queryForObject("SELECT state FROM desk_draft WHERE id=?", String.class, id));
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM desk_audit", Integer.class));
    }

    @Test
    void authenticationTenantAndRoleAreHostOwned() {
        assertEquals(401, status(() -> controller.list(null)));
        String id = draft();
        assertEquals(List.of(), ((Map<?, ?>) controller.list(OTHER)).get("drafts"));
        assertEquals(403, status(() -> controller.review(ANALYST, id, new DeskController.ReviewRequest("approved"))));
        assertEquals(400, status(() -> controller.create(OTHER, new DeskController.DraftRequest("ticket-100", "Read."))));
    }

    @Test
    void invalidModelOutputAndForbiddenToolHaveNoStoredEffects() {
        Model empty = request -> Response.of(Message.assistant("No draft.", List.of()));
        assertThrows(IllegalArgumentException.class, () -> agent.propose("acme", "ticket-100", "help", empty));
        Model hostile = request -> Response.of(Message.assistant("",
                List.of(new ToolCall("bad", "execute_remediation", Map.of()))));
        assertThrows(RuntimeException.class, () -> agent.propose("acme", "ticket-100", "execute", hostile));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM desk_draft", Integer.class));
    }

    @Test
    void invalidDecisionDoesNotTransitionOrAudit() {
        String id = draft();
        assertEquals(400, status(() -> controller.review(REVIEWER, id, new DeskController.ReviewRequest("execute"))));
        assertEquals("pending", jdbc.queryForObject("SELECT state FROM desk_draft WHERE id=?", String.class, id));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM desk_audit", Integer.class));
    }

    private static int status(org.junit.jupiter.api.function.Executable action) {
        ResponseStatusException error = assertThrows(ResponseStatusException.class, action::execute);
        return error.getStatusCode().value();
    }
}
