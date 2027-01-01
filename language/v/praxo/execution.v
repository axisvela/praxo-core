@[has_globals]
module praxo

import sync
import time

pub struct ExecutionCorrelation {
pub:
	run_id        string
	root_run_id   string
	parent_run_id string
	session_id    string
}

@[heap]
pub struct ThreadScopeState {
mut:
	deadline_active      bool
	deadline_at_ns       i64
	deadline_owned_flag  bool
	secondary_links      []SecondaryLink
	correlation_current  ExecutionCorrelation
	correlation_active   bool
	lifecycle_scope_active      bool
	lifecycle_scope_run_id      string
	lifecycle_scope_root_run_id string
	lifecycle_scope_parent_run_id string
	lifecycle_scope_session_id  string
	lifecycle_scope_sequence    u64
}

type ScopeTls = sync.ThreadLocalStorage[&ThreadScopeState]

__global scope_state_tls &ScopeTls

fn ensure_scope_state_tls() &ScopeTls {
	if scope_state_tls == unsafe { nil } {
		mut empty := &ThreadScopeState{}
		mut created := sync.new_tls[&ThreadScopeState](empty) or { panic(err) }
		created.set(unsafe { nil }) or { panic(err) }
		scope_state_tls = &created
	}
	return scope_state_tls
}

fn scope_state() &ThreadScopeState {
	mut tls := ensure_scope_state_tls()
	mut raw := tls.get() or { panic(err) }
	if raw == unsafe { nil } {
		mut fresh := &ThreadScopeState{}
		tls.set(fresh) or { panic(err) }
		return fresh
	}
	return raw
}

fn init() {
	ensure_scope_state_tls()
}

struct CorrelationScope {
mut:
	previous        ExecutionCorrelation
	previous_active bool
	entered         bool
}

fn enter_correlation(run_id string, session_id string) CorrelationScope {
	mut state := scope_state()
	previous := state.correlation_current
	previous_active := state.correlation_active
	parent_run_id := if previous_active { previous.run_id } else { '' }
	mut root_run_id := run_id
	if parent_run_id != '' {
		root_run_id = if previous.root_run_id != '' { previous.root_run_id } else { parent_run_id }
	}
	state.correlation_current = ExecutionCorrelation{
		run_id: run_id
		root_run_id: root_run_id
		parent_run_id: parent_run_id
		session_id: session_id
	}
	state.correlation_active = true
	return CorrelationScope{
		previous: previous
		previous_active: previous_active
		entered: true
	}
}

fn (mut scope CorrelationScope) close() {
	if !scope.entered {
		return
	}
	mut state := scope_state()
	state.correlation_current = scope.previous
	state.correlation_active = scope.previous_active
	scope.entered = false
}

pub fn current_correlation() ?ExecutionCorrelation {
	state := scope_state()
	if !state.correlation_active {
		return none
	}
	return state.correlation_current
}

struct SecondaryLink {
	primary   string
	secondary string
}

pub struct DeadlineScope {
mut:
	previous_active  bool
	previous_at_ns   i64
	previous_owned   bool
	previous_active_set bool
}

pub fn deadline_scope(timeout_ms i64) DeadlineScope {
	mut state := scope_state()
	previous_active := state.deadline_active
	previous_at := state.deadline_at_ns
	previous_owned := state.deadline_owned_flag
	state.deadline_active = true
	state.deadline_at_ns = time.now().unix_nano() + timeout_ms * 1_000_000
	state.deadline_owned_flag = true
	return DeadlineScope{
		previous_active: previous_active
		previous_at_ns: previous_at
		previous_owned: previous_owned
		previous_active_set: true
	}
}

pub fn (mut scope DeadlineScope) close() {
	if !scope.previous_active_set {
		return
	}
	mut state := scope_state()
	state.deadline_active = scope.previous_active
	state.deadline_at_ns = scope.previous_at_ns
	state.deadline_owned_flag = scope.previous_owned
	scope.previous_active_set = false
}

pub fn current_deadline_ns() ?i64 {
	state := scope_state()
	if !state.deadline_active {
		return none
	}
	return state.deadline_at_ns
}

pub fn remaining_time_ms() ?i64 {
	state := scope_state()
	if !state.deadline_active {
		return none
	}
	remaining := state.deadline_at_ns - time.now().unix_nano()
	if remaining <= 0 {
		return i64(0)
	}
	return remaining / 1_000_000
}

pub fn deadline_expired() bool {
	state := scope_state()
	if !state.deadline_active {
		return false
	}
	return time.now().unix_nano() >= state.deadline_at_ns
}

pub fn deadline_owned() bool {
	state := scope_state()
	return state.deadline_active && state.deadline_owned_flag
}

pub const effect_committed = 'committed'
pub const effect_no_effect = 'no-effect'
pub const effect_unknown = 'unknown'

pub struct OutcomeRecord {
pub mut:
	run_id           string
	session_id       string
	state            string
	reason           string
	effect_certainty string
	retry_authorized bool
}

pub type OutcomeLedger = fn (record OutcomeRecord) !

@[heap]
pub struct MemoryOutcomeLedger {
pub mut:
	records []OutcomeRecord
}

pub fn memory_outcome_ledger() &MemoryOutcomeLedger {
	return &MemoryOutcomeLedger{}
}

pub fn validate_outcome_record(record OutcomeRecord) ! {
	if record.run_id.trim_space() == '' {
		return praxo_error('AGENT_INVALID_OPTIONS', 'execution: outcome run id required')
	}
	if record.state !in ['succeeded', 'failed', 'cancelled'] {
		return praxo_error('AGENT_INVALID_OPTIONS', 'execution: invalid state: ${record.state}')
	}
	if record.reason.trim_space() == '' {
		return praxo_error('AGENT_INVALID_OPTIONS', 'execution: reason code required')
	}
	if record.effect_certainty !in [effect_committed, effect_no_effect, effect_unknown] {
		return praxo_error('AGENT_INVALID_OPTIONS', 'execution: invalid effect certainty')
	}
	if record.retry_authorized && record.effect_certainty == effect_unknown {
		return praxo_error('AGENT_INVALID_OPTIONS', 'execution: retry requires known effect certainty')
	}
}

pub fn (mut ledger MemoryOutcomeLedger) record_outcome(record OutcomeRecord) ! {
	validate_outcome_record(record)!
	for index, existing in ledger.records {
		if existing.run_id == record.run_id {
			ledger.records[index] = record
			return
		}
	}
	ledger.records << record
}

pub fn (ledger &MemoryOutcomeLedger) load_outcome(run_id string) ?OutcomeRecord {
	for record in ledger.records {
		if record.run_id == run_id {
			return record
		}
	}
	return none
}

pub fn (ledger &MemoryOutcomeLedger) all_records() []OutcomeRecord {
	return ledger.records.clone()
}

pub fn attach_secondary(primary IError, secondary IError) IError {
	mut state := scope_state()
	primary_text := primary.msg()
	secondary_text := secondary.msg()
	for link in state.secondary_links {
		if link.primary == primary_text && link.secondary == secondary_text {
			return primary
		}
	}
	state.secondary_links << SecondaryLink{
		primary: primary_text
		secondary: secondary_text
	}
	return primary
}

pub fn transfer_secondary(source IError, target IError) IError {
	state := scope_state()
	source_text := source.msg()
	for link in state.secondary_links.clone() {
		if link.primary == source_text {
			attach_secondary(target, error(link.secondary))
		}
	}
	return target
}

pub fn secondary_errors(primary IError) []string {
	state := scope_state()
	primary_text := primary.msg()
	mut result := []string{}
	for link in state.secondary_links {
		if link.primary == primary_text {
			result << link.secondary
		}
	}
	return result
}
