#include "praxo/execution.hpp"

#include <algorithm>
#include <cctype>
#include <exception>
#include <utility>

#include "execution_internal.hpp"

namespace praxo {

namespace {

struct SecondaryFallbackEntry {
    std::exception_ptr primary;
    std::vector<std::exception_ptr> secondary;
};

thread_local std::vector<SecondaryFallbackEntry> fallback_secondary;

void add_fallback_secondary(std::exception_ptr primary,
                            std::exception_ptr secondary) {
    for (auto& entry : fallback_secondary) {
        if (entry.primary == primary) {
            for (const auto& existing : entry.secondary) {
                if (existing == secondary) return;
            }
            entry.secondary.push_back(std::move(secondary));
            return;
        }
    }
    if (fallback_secondary.size() >= 128) {
        fallback_secondary.erase(fallback_secondary.begin());
    }
    fallback_secondary.push_back(
        SecondaryFallbackEntry{primary, {std::move(secondary)}});
}

std::vector<std::exception_ptr> find_fallback_secondary(
    std::exception_ptr primary) {
    for (const auto& entry : fallback_secondary) {
        if (entry.primary == primary) return entry.secondary;
    }
    return {};
}

bool blank(const std::string& value) {
    for (const unsigned char ch : value) {
        if (!std::isspace(ch)) return false;
    }
    return true;
}

thread_local std::optional<detail::DeadlineState> current_deadline_state;
thread_local std::optional<ExecutionCorrelation> current_correlation_state;

}  // namespace

std::optional<ExecutionCorrelation> current_correlation() noexcept {
    try {
        return current_correlation_state;
    } catch (...) {
        return std::nullopt;
    }
}

namespace detail {

CorrelationScope::CorrelationScope(
    std::optional<ExecutionCorrelation> previous)
    : previous_(std::move(previous)) {}

CorrelationScope::CorrelationScope(CorrelationScope&& other) noexcept
    : previous_(std::move(other.previous_)), active_(other.active_) {
    other.active_ = false;
}

CorrelationScope& CorrelationScope::operator=(
    CorrelationScope&& other) noexcept {
    if (this != &other) {
        if (active_) current_correlation_state = previous_;
        previous_ = std::move(other.previous_);
        active_ = other.active_;
        other.active_ = false;
    }
    return *this;
}

CorrelationScope::~CorrelationScope() {
    if (active_) current_correlation_state = previous_;
}

CorrelationScope enter_correlation(const std::string& run_id,
                                   const std::string& session_id) {
    auto previous = current_correlation_state;
    ExecutionCorrelation next;
    next.run_id = run_id;
    next.root_run_id = run_id;
    next.session_id = session_id;
    if (previous && !previous->run_id.empty()) {
        next.root_run_id = !previous->root_run_id.empty()
            ? previous->root_run_id : previous->run_id;
        next.parent_run_id = previous->run_id;
    }
    current_correlation_state = std::move(next);
    return CorrelationScope(std::move(previous));
}

CorrelationScope install_correlation(
    const std::optional<ExecutionCorrelation>& correlation) {
    auto previous = current_correlation_state;
    current_correlation_state = correlation;
    return CorrelationScope(std::move(previous));
}

}  // namespace detail

std::exception_ptr attach_secondary(std::exception_ptr primary,
                                    std::exception_ptr secondary) {
    if (!secondary) return primary;
    if (!primary) return secondary;
    if (primary == secondary) return primary;
    try {
        std::rethrow_exception(primary);
    } catch (std::exception& error) {
        if (auto* carrier = dynamic_cast<SecondaryErrorCarrier*>(&error)) {
            carrier->add_secondary(secondary);
            return primary;
        }
    } catch (...) {
    }
    add_fallback_secondary(primary, secondary);
    return primary;
}

void attach_secondary(SecondaryErrorCarrier& primary,
                      std::exception_ptr secondary) {
    if (!secondary) return;
    primary.add_secondary(std::move(secondary));
}

std::vector<std::exception_ptr> secondary_errors(std::exception_ptr error) {
    if (!error) return {};
    try {
        std::rethrow_exception(error);
    } catch (std::exception& failure) {
        if (auto* carrier = dynamic_cast<SecondaryErrorCarrier*>(&failure)) {
            return carrier->secondary_errors();
        }
    } catch (...) {
    }
    return find_fallback_secondary(error);
}

std::vector<std::exception_ptr> secondary_errors(
    const std::exception& error) {
    if (auto* carrier = dynamic_cast<const SecondaryErrorCarrier*>(&error)) {
        return carrier->secondary_errors();
    }
    return secondary_errors(std::current_exception());
}

void validate_outcome_record(const OutcomeRecord& record) {
    if (blank(record.run_id)) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "execution: outcome run id required");
    }
    if (record.state != "succeeded" && record.state != "failed" &&
        record.state != "cancelled") {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "execution: invalid state: " + record.state);
    }
    if (blank(record.reason)) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "execution: reason code required");
    }
    switch (record.effect_certainty) {
        case EffectCertainty::Committed:
        case EffectCertainty::NoEffect:
        case EffectCertainty::Unknown:
            break;
        default:
            throw PraxoError("AGENT_INVALID_OPTIONS",
                             "execution: invalid effect certainty");
    }
    if (record.retry_authorized &&
        record.effect_certainty == EffectCertainty::Unknown) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "execution: retry requires known effect certainty");
    }
}

CallbackOutcomeLedger::CallbackOutcomeLedger(
    std::function<void(const OutcomeRecord&)> callback)
    : callback_(std::move(callback)) {}

void CallbackOutcomeLedger::record_outcome(const OutcomeRecord& record) {
    validate_outcome_record(record);
    if (!callback_) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "execution: outcome callback required");
    }
    callback_(record);
}

void MemoryOutcomeLedger::record_outcome(const OutcomeRecord& record) {
    validate_outcome_record(record);
    std::lock_guard<std::mutex> lock(mutex_);
    bool found = false;
    for (auto& entry : records_) {
        if (entry.first == record.run_id) {
            entry.second = record;
            found = true;
            break;
        }
    }
    if (!found) {
        order_.push_back(record.run_id);
        records_.emplace_back(record.run_id, record);
    }
}

std::optional<OutcomeRecord> MemoryOutcomeLedger::load_outcome(
    const std::string& run_id) const {
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& entry : records_) {
        if (entry.first == run_id) return entry.second;
    }
    return std::nullopt;
}

std::vector<OutcomeRecord> MemoryOutcomeLedger::all_records() const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<OutcomeRecord> out;
    out.reserve(records_.size());
    for (const auto& run_id : order_) {
        for (const auto& entry : records_) {
            if (entry.first == run_id) {
                out.push_back(entry.second);
                break;
            }
        }
    }
    return out;
}

DeadlineScope::DeadlineScope(std::optional<detail::DeadlineState> previous)
    : previous_(std::move(previous)) {}

DeadlineScope::DeadlineScope(DeadlineScope&& other) noexcept
    : previous_(std::move(other.previous_)), active_(other.active_) {
    other.active_ = false;
}

DeadlineScope& DeadlineScope::operator=(DeadlineScope&& other) noexcept {
    if (this == &other) return *this;
    if (active_) current_deadline_state = previous_;
    previous_ = std::move(other.previous_);
    active_ = other.active_;
    other.active_ = false;
    return *this;
}

DeadlineScope::~DeadlineScope() {
    if (active_) current_deadline_state = previous_;
}

DeadlineScope enter_deadline(std::chrono::milliseconds timeout) {
    const auto now = std::chrono::steady_clock::now();
    auto at = now + (timeout.count() > 0 ? timeout
                                          : std::chrono::milliseconds::zero());
    if (current_deadline_state && current_deadline_state->at < at) {
        at = current_deadline_state->at;
    }
    auto previous = current_deadline_state;
    current_deadline_state = detail::DeadlineState{at, true};
    return DeadlineScope(std::move(previous));
}

namespace detail {

DeadlineSnapshot capture_deadline() noexcept {
    DeadlineSnapshot snapshot;
    if (current_deadline_state) {
        snapshot.active = true;
        snapshot.deadline = current_deadline_state->at;
        snapshot.owned = current_deadline_state->owned;
    }
    return snapshot;
}

DeadlineScope install_deadline(const DeadlineSnapshot& snapshot) {
    auto previous = current_deadline_state;
    if (snapshot.active && snapshot.deadline) {
        current_deadline_state =
            DeadlineState{*snapshot.deadline, snapshot.owned};
    } else {
        current_deadline_state = std::nullopt;
    }
    return DeadlineScope(std::move(previous));
}

}  // namespace detail

bool deadline_active() noexcept {
    return current_deadline_state.has_value();
}

std::optional<std::chrono::steady_clock::time_point> current_deadline() noexcept {
    if (!current_deadline_state) return std::nullopt;
    return current_deadline_state->at;
}

std::optional<std::chrono::milliseconds> remaining_time() noexcept {
    if (!current_deadline_state) return std::nullopt;
    const auto now = std::chrono::steady_clock::now();
    if (now >= current_deadline_state->at) {
        return std::chrono::milliseconds::zero();
    }
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        current_deadline_state->at - now);
}

std::optional<std::chrono::milliseconds> deadline_remaining() noexcept {
    return remaining_time();
}

bool deadline_expired() noexcept {
    return current_deadline_state &&
           std::chrono::steady_clock::now() >= current_deadline_state->at;
}

bool deadline_owned() noexcept {
    return current_deadline_state && current_deadline_state->owned;
}

}  // namespace praxo
