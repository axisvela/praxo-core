use serde_json::Value;

use super::error::DelegationError;
use crate::contract04::config::parse::parse_strict_json;

pub const MAX_PORTABLE_INT: u64 = 2147483647;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub child_runs: u64,
    pub model_calls: u64,
    pub tool_calls: u64,
    pub max_depth: u64,
}

impl Limits {
    pub fn new(
        child_runs: u64,
        model_calls: u64,
        tool_calls: u64,
        max_depth: u64,
    ) -> Result<Self, DelegationError> {
        let limits = Self {
            child_runs,
            model_calls,
            tool_calls,
            max_depth,
        };
        limits.validate()?;
        Ok(limits)
    }

    pub fn validate(&self) -> Result<(), DelegationError> {
        for value in [self.child_runs, self.model_calls, self.tool_calls, self.max_depth] {
            if value > MAX_PORTABLE_INT {
                return Err(DelegationError::input());
            }
        }
        Ok(())
    }
}

fn portable_int(value: &Value) -> Option<u64> {
    let number = value.as_i64()?;
    if (0..=MAX_PORTABLE_INT as i64).contains(&number) {
        Some(number as u64)
    } else {
        None
    }
}

fn strict_fields(data: &[u8]) -> Result<serde_json::Map<String, Value>, DelegationError> {
    let value = parse_strict_json(data).map_err(|_| DelegationError::input())?;
    let obj = value.as_object().ok_or_else(DelegationError::input)?;
    if obj.values().any(Value::is_null) {
        return Err(DelegationError::input());
    }
    Ok(obj.clone())
}

pub fn parse_limits(data: &[u8]) -> Result<Limits, DelegationError> {
    let obj = strict_fields(data)?;
    if obj.len() != 4 {
        return Err(DelegationError::input());
    }
    let mut get = |key: &str| obj.get(key).and_then(portable_int).ok_or_else(DelegationError::input);
    Ok(Limits {
        child_runs: get("childRuns")?,
        model_calls: get("modelCalls")?,
        tool_calls: get("toolCalls")?,
        max_depth: get("maxDepth")?,
    })
}

pub fn parse_launch(data: &[u8]) -> Result<(String, Vec<String>), DelegationError> {
    let obj = strict_fields(data)?;
    for key in [
        "depth",
        "maxDepth",
        "limits",
        "ledger",
        "allowNoPolicy",
        "parent",
        "policy",
        "registry",
    ] {
        if obj.contains_key(key) {
            return Err(DelegationError::reset());
        }
    }
    if obj.len() != 2 || !obj.contains_key("prompt") || !obj.contains_key("tools") {
        return Err(DelegationError::input());
    }
    let prompt = obj
        .get("prompt")
        .and_then(Value::as_str)
        .ok_or_else(DelegationError::input)?
        .to_string();
    let scope = string_list(obj.get("tools"))?;
    Ok((prompt, scope))
}

fn string_list(value: Option<&Value>) -> Result<Vec<String>, DelegationError> {
    let items = value.and_then(Value::as_array).ok_or_else(DelegationError::input)?;
    items
        .iter()
        .map(|item| {
            item.as_str()
                .map(str::to_string)
                .ok_or_else(DelegationError::input)
        })
        .collect()
}

#[derive(Debug, Clone)]
pub struct RootBudgetSpec {
    pub limits: Limits,
    pub tools: Vec<String>,
    pub delegable: Vec<String>,
    pub ceiling: Vec<String>,
    pub denied_tools: Vec<String>,
    pub policy_error: bool,
}

impl RootBudgetSpec {
    pub fn from_value(value: &Value) -> Result<Self, DelegationError> {
        let obj = value.as_object().ok_or_else(DelegationError::input)?;
        let limits_obj = obj
            .get("limits")
            .and_then(Value::as_object)
            .ok_or_else(DelegationError::input)?;
        if limits_obj.len() != 3 {
            return Err(DelegationError::input());
        }
        let mut get_limit = |key: &str| {
            limits_obj
                .get(key)
                .and_then(portable_int)
                .ok_or_else(DelegationError::input)
        };
        let limits = Limits::new(
            get_limit("childRuns")?,
            get_limit("modelCalls")?,
            get_limit("toolCalls")?,
            obj.get("maxDepth")
                .and_then(portable_int)
                .ok_or_else(DelegationError::input)?,
        )?;
        let denied_tools = match obj.get("deniedTools") {
            Some(value) => string_list(Some(value))?,
            None => Vec::new(),
        };
        let policy_error = match obj.get("policyError") {
            Some(value) => value.as_bool().ok_or_else(DelegationError::input)?,
            None => false,
        };
        Ok(Self {
            limits,
            tools: string_list(obj.get("tools"))?,
            delegable: string_list(obj.get("delegable"))?,
            ceiling: string_list(obj.get("ceiling"))?,
            denied_tools,
            policy_error,
        })
    }
}
