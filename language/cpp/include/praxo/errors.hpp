#pragma once

#include <exception>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace praxo {

class SecondaryErrorCarrier {
public:
    virtual ~SecondaryErrorCarrier() = default;
    virtual void add_secondary(std::exception_ptr error) = 0;
    virtual std::vector<std::exception_ptr> secondary_errors() const = 0;
};

class PraxoError : public std::runtime_error, public SecondaryErrorCarrier {
public:
    PraxoError(std::string code, const std::string& message)
        : std::runtime_error(message), code_(std::move(code)) {}

    const std::string& code() const noexcept { return code_; }

    void add_secondary(std::exception_ptr error) override {
        if (!error) return;
        for (const auto& existing : secondary_) {
            if (existing == error) return;
        }
        secondary_.push_back(std::move(error));
    }

    std::vector<std::exception_ptr> secondary_errors() const override {
        return secondary_;
    }

private:
    std::string code_;
    std::vector<std::exception_ptr> secondary_;
};

std::exception_ptr attach_secondary(std::exception_ptr primary,
                                    std::exception_ptr secondary);
void attach_secondary(SecondaryErrorCarrier& primary,
                      std::exception_ptr secondary);
std::vector<std::exception_ptr> secondary_errors(std::exception_ptr error);
std::vector<std::exception_ptr> secondary_errors(const std::exception& error);

}  // namespace praxo
