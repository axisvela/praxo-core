#pragma once

#include <chrono>
#include <cstddef>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

#include "praxo/errors.hpp"

namespace praxo {

enum class EffectCertainty { Committed, NoEffect, Unknown };

inline const char* effect_certainty_wire(EffectCertainty certainty) noexcept {
    switch (certainty) {
        case EffectCertainty::Committed: return "committed";
        case EffectCertainty::NoEffect: return "no-effect";
        case EffectCertainty::Unknown: return "unknown";
    }
    return "unknown";
}

struct OutcomeRecord {
    std::string run_id;
    std::string session_id;
    std::string state;
    std::string reason;
    EffectCertainty effect_certainty = EffectCertainty::Unknown;
    bool retry_authorized = false;

    bool operator==(const OutcomeRecord&) const = default;
};

struct ExecutionCorrelation {
    std::string run_id;
    std::string root_run_id;
    std::string parent_run_id;
    std::string session_id;

    bool operator==(const ExecutionCorrelation&) const = default;
};

std::optional<ExecutionCorrelation> current_correlation() noexcept;

void validate_outcome_record(const OutcomeRecord& record);

class OutcomeLedger {
public:
    virtual ~OutcomeLedger() = default;
    virtual void record_outcome(const OutcomeRecord& record) = 0;
};

class CallbackOutcomeLedger : public OutcomeLedger {
public:
    explicit CallbackOutcomeLedger(
        std::function<void(const OutcomeRecord&)> callback);
    void record_outcome(const OutcomeRecord& record) override;

private:
    std::function<void(const OutcomeRecord&)> callback_;
};

class MemoryOutcomeLedger : public OutcomeLedger {
public:
    MemoryOutcomeLedger() = default;
    void record_outcome(const OutcomeRecord& record) override;
    std::optional<OutcomeRecord> load_outcome(const std::string& run_id) const;
    bool load_outcome(const std::string& run_id, OutcomeRecord& record) const {
        auto found = load_outcome(run_id);
        if (!found) return false;
        record = *found;
        return true;
    }
    std::vector<OutcomeRecord> all_records() const;
    std::optional<OutcomeRecord> load(const std::string& run_id) const {
        return load_outcome(run_id);
    }
    std::vector<OutcomeRecord> records() const { return all_records(); }
    std::vector<OutcomeRecord> all() const { return all_records(); }
    static void validate(const OutcomeRecord& record) {
        validate_outcome_record(record);
    }

private:
    mutable std::mutex mutex_;
    std::vector<std::string> order_;
    std::vector<std::pair<std::string, OutcomeRecord>> records_;
};

class OutcomeLedgerOption {
public:
    OutcomeLedgerOption() = default;
    OutcomeLedgerOption(std::nullptr_t) {}
    OutcomeLedgerOption(OutcomeLedger* ledger)
        : ledger_(ledger, [](OutcomeLedger*) {}) {}
    OutcomeLedgerOption(OutcomeLedger& ledger)
        : ledger_(&ledger, [](OutcomeLedger*) {}) {}
    OutcomeLedgerOption(std::shared_ptr<OutcomeLedger> ledger)
        : ledger_(std::move(ledger)) {}
    template <typename T,
              std::enable_if_t<std::is_base_of_v<OutcomeLedger, T> &&
                                   !std::is_same_v<OutcomeLedger, T>,
                               int> = 0>
    OutcomeLedgerOption(std::shared_ptr<T> ledger)
        : ledger_(std::move(ledger)) {}
    OutcomeLedgerOption(std::function<void(const OutcomeRecord&)> callback)
        : ledger_(callback
                      ? std::shared_ptr<OutcomeLedger>(
                            std::make_shared<CallbackOutcomeLedger>(
                                std::move(callback)))
                      : nullptr) {}
    template <typename Fn,
              std::enable_if_t<
                  !std::is_base_of_v<OutcomeLedger, std::decay_t<Fn>> &&
                      !std::is_convertible_v<std::decay_t<Fn>*, OutcomeLedger*> &&
                      std::is_invocable_r_v<void, std::decay_t<Fn>&,
                                            const OutcomeRecord&>,
                  int> = 0>
    OutcomeLedgerOption(Fn&& callback)
        : ledger_(std::make_shared<CallbackOutcomeLedger>(
              std::function<void(const OutcomeRecord&)>(
                  std::forward<Fn>(callback)))) {}

    explicit operator bool() const noexcept {
        return static_cast<bool>(ledger_);
    }
    OutcomeLedger* get() const noexcept { return ledger_.get(); }
    OutcomeLedger* operator->() const noexcept { return ledger_.get(); }
    OutcomeLedger& operator*() const noexcept { return *ledger_; }
    void record_outcome(const OutcomeRecord& record) const {
        if (ledger_) ledger_->record_outcome(record);
    }

private:
    std::shared_ptr<OutcomeLedger> ledger_;
};

namespace detail {

struct DeadlineState {
    std::chrono::steady_clock::time_point at;
    bool owned = false;
};

struct DeadlineSnapshot;

}  // namespace detail

class DeadlineScope;

namespace detail {
DeadlineScope install_deadline(const DeadlineSnapshot& snapshot);
}  // namespace detail

class DeadlineScope {
public:
    DeadlineScope(DeadlineScope&& other) noexcept;
    DeadlineScope& operator=(DeadlineScope&& other) noexcept;
    DeadlineScope(const DeadlineScope&) = delete;
    DeadlineScope& operator=(const DeadlineScope&) = delete;
    ~DeadlineScope();

private:
    friend DeadlineScope enter_deadline(std::chrono::milliseconds timeout);
    friend DeadlineScope detail::install_deadline(
        const detail::DeadlineSnapshot& snapshot);

    explicit DeadlineScope(std::optional<detail::DeadlineState> previous);
    std::optional<detail::DeadlineState> previous_;
    bool active_ = true;
};

DeadlineScope enter_deadline(std::chrono::milliseconds timeout);
bool deadline_active() noexcept;
std::optional<std::chrono::steady_clock::time_point> current_deadline() noexcept;
std::optional<std::chrono::milliseconds> remaining_time() noexcept;
std::optional<std::chrono::milliseconds> deadline_remaining() noexcept;
bool deadline_expired() noexcept;
bool deadline_owned() noexcept;

}  // namespace praxo
