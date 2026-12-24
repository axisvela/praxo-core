use std::collections::HashMap;
use std::sync::{Arc, Mutex, Weak};

use super::error::DelegationError;
use super::input::Limits;
use super::node::NodeInner;

pub(crate) const UNIT_CHILD: usize = 0;
pub(crate) const UNIT_MODEL: usize = 1;
pub(crate) const UNIT_TOOL: usize = 2;

const STATE_PENDING: u8 = 0;
const STATE_DISPATCHED: u8 = 1;
const STATE_RELEASED: u8 = 2;

struct ReservationRecord {
    owner: Weak<NodeInner>,
    unit: usize,
    state: u8,
}

struct LedgerState {
    used: [u64; 3],
    reserved: [u64; 3],
    next_id: u64,
    records: HashMap<u64, ReservationRecord>,
}

pub(crate) struct Ledger {
    limits: Limits,
    state: Mutex<LedgerState>,
}

fn lock<'a>(mutex: &'a Mutex<LedgerState>) -> std::sync::MutexGuard<'a, LedgerState> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl Ledger {
    pub fn new(limits: Limits) -> Result<Arc<Self>, DelegationError> {
        limits.validate()?;
        Ok(Arc::new(Self {
            limits,
            state: Mutex::new(LedgerState {
                used: [0, 0, 0],
                reserved: [0, 0, 0],
                next_id: 1,
                records: HashMap::new(),
            }),
        }))
    }

    pub fn limits(&self) -> Limits {
        self.limits
    }

    fn unit_limit(&self, unit: usize) -> u64 {
        match unit {
            UNIT_CHILD => self.limits.child_runs,
            UNIT_MODEL => self.limits.model_calls,
            UNIT_TOOL => self.limits.tool_calls,
            _ => 0,
        }
    }

    pub fn reserve(self: &Arc<Self>, owner: &Arc<NodeInner>, unit: usize) -> Result<u64, DelegationError> {
        if !matches!(unit, UNIT_MODEL | UNIT_TOOL | UNIT_CHILD) {
            return Err(DelegationError::new(super::error::DelegationErrorKind::Unit, "unsupported budget unit"));
        }
        let mut state = lock(&self.state);
        if owner.is_canceled() {
            return Err(DelegationError::cancelled());
        }
        if state.used[unit] + state.reserved[unit] >= self.unit_limit(unit) {
            return Err(DelegationError::budget());
        }
        let id = state.next_id;
        state.next_id += 1;
        state.reserved[unit] += 1;
        state.records.insert(
            id,
            ReservationRecord {
                owner: Arc::downgrade(owner),
                unit,
                state: STATE_PENDING,
            },
        );
        Ok(id)
    }

    pub fn dispatch_id(&self, id: u64) -> Result<(), DelegationError> {
        let mut state = lock(&self.state);
        let (unit, canceled) = {
            let record = state.records.get(&id).ok_or_else(DelegationError::reservation)?;
            if record.state != STATE_PENDING {
                return Err(DelegationError::reservation());
            }
            let canceled = record
                .owner
                .upgrade()
                .map(|owner| owner.is_canceled())
                .unwrap_or(true);
            (record.unit, canceled)
        };
        if canceled {
            if let Some(record) = state.records.get_mut(&id) {
                record.state = STATE_RELEASED;
            }
            state.reserved[unit] -= 1;
            return Err(DelegationError::cancelled());
        }
        if let Some(record) = state.records.get_mut(&id) {
            record.state = STATE_DISPATCHED;
        }
        state.reserved[unit] -= 1;
        state.used[unit] += 1;
        Ok(())
    }

    pub fn release_id(&self, id: u64) -> Result<(), DelegationError> {
        let mut state = lock(&self.state);
        let unit = {
            let record = state.records.get(&id).ok_or_else(DelegationError::reservation)?;
            if record.state != STATE_PENDING {
                return Err(DelegationError::reservation());
            }
            record.unit
        };
        if let Some(record) = state.records.get_mut(&id) {
            record.state = STATE_RELEASED;
        }
        state.reserved[unit] -= 1;
        Ok(())
    }

    pub fn is_pending(&self, id: u64) -> bool {
        lock(&self.state)
            .records
            .get(&id)
            .map(|record| record.state == STATE_PENDING)
            .unwrap_or(false)
    }

    pub fn release_canceled(&self) {
        let mut state = lock(&self.state);
        let to_release: Vec<u64> = state
            .records
            .iter()
            .filter(|(_, record)| {
                record.state == STATE_PENDING
                    && record
                        .owner
                        .upgrade()
                        .map(|owner| owner.is_canceled())
                        .unwrap_or(true)
            })
            .map(|(id, _)| *id)
            .collect();
        for id in to_release {
            if let Some(record) = state.records.get_mut(&id) {
                let unit = record.unit;
                record.state = STATE_RELEASED;
                state.reserved[unit] -= 1;
            }
        }
    }

    pub fn admit_child(&self, parent: &Arc<NodeInner>) -> Result<(), DelegationError> {
        let mut state = lock(&self.state);
        if parent.is_canceled() {
            return Err(DelegationError::cancelled());
        }
        if state.used[UNIT_CHILD] + state.reserved[UNIT_CHILD] >= self.limits.child_runs {
            return Err(DelegationError::budget());
        }
        state.used[UNIT_CHILD] += 1;
        Ok(())
    }

    pub fn usage(&self) -> [u64; 3] {
        lock(&self.state).used
    }
}
