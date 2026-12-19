#pragma once

#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "praxo/candidate.hpp"

namespace praxo::candidate::internal {

class BoundaryModel : public Model {
public:
    explicit BoundaryModel(std::shared_ptr<Model> inner) : inner_(std::move(inner)) {}

    Response generate(const Request& request) override {
        auto inner = inner_;
        return detail::call(Boundary::ModelGenerate,
                            [&] { return inner->generate(request); });
    }

    Response generate_stream(
        const Request& request,
        const std::function<void(const std::string&)>& on_delta) override {
        if (dynamic_cast<StreamingModel*>(inner_.get()) == nullptr) {
            throw ExecutionFailure("MODEL_OPERATION_UNSUPPORTED", "model", "model.stream");
        }
        auto inner = inner_;
        return detail::call(Boundary::ModelStream,
                            [&] { return inner->generate_stream(request, on_delta); });
    }

private:
    std::shared_ptr<Model> inner_;
};

class BoundaryTool : public Tool {
public:
    explicit BoundaryTool(std::shared_ptr<Tool> inner) : inner_(std::move(inner)) {}

    std::string name() const override { return inner_->name(); }
    std::string description() const override { return inner_->description(); }
    ToolSpec spec() const override { return inner_->spec(); }

    Json invoke(const Json& arguments) override {
        auto inner = inner_;
        return detail::call(Boundary::ToolInvoke,
                            [&] { return inner->invoke(arguments); });
    }

private:
    std::shared_ptr<Tool> inner_;
};

class BoundarySink : public EventSink {
public:
    explicit BoundarySink(EventSink* inner) : inner_(inner) {}

    void emit(const Event& event) override {
        if (!inner_) return;
        Event outgoing = event;
        if (event.type == "run.completed") completed_ = true;
        if (event.type == "run.failed") {
            if (completed_) return;
            ExecutionFailure failure =
                classify(std::current_exception(), Boundary::RunExecute);
            outgoing.data = failure.projection();
        }
        EventSink* inner = inner_;
        detail::call(Boundary::SinkEmit, [&] { inner->emit(outgoing); });
    }

private:
    EventSink* inner_;
    bool completed_ = false;
};

inline std::vector<Middleware> wrap_middleware(const std::vector<Middleware>& source) {
    std::vector<Middleware> out;
    out.reserve(source.size());
    for (const auto& entry : source) {
        Middleware wrapped;
        if (entry.before_run) {
            auto fn = entry.before_run;
            wrapped.before_run = [fn](const std::string& run_id,
                                      const std::string& prompt) {
                detail::call(Boundary::MiddlewareInvoke,
                             [&] { fn(run_id, prompt); });
            };
        }
        if (entry.after_run) {
            auto fn = entry.after_run;
            wrapped.after_run = [fn](const RunResult* result,
                                     const std::string* error) {
                detail::call(Boundary::MiddlewareInvoke,
                             [&] { fn(result, error); });
            };
        }
        if (entry.before_tool) {
            auto fn = entry.before_tool;
            wrapped.before_tool = [fn](ToolCall call) {
                return detail::call(Boundary::MiddlewareInvoke,
                                    [&] { return fn(std::move(call)); });
            };
        }
        out.push_back(std::move(wrapped));
    }
    return out;
}

}  // namespace praxo::candidate::internal
