use std::sync::{Arc, Mutex};

use super::error::DelegationError;
use super::ledger::Ledger;

#[derive(Clone)]
pub struct Reservation {
    ledger: Arc<Ledger>,
    id: u64,
}

impl Reservation {
    pub(crate) fn new(ledger: Arc<Ledger>, id: u64) -> Self {
        Self { ledger, id }
    }

    pub fn release(&self) -> Result<(), DelegationError> {
        self.ledger.release_id(self.id)
    }

    pub fn is_pending(&self) -> bool {
        self.ledger.is_pending(self.id)
    }

    pub(crate) fn dispatch_budget(&self) -> Result<(), DelegationError> {
        self.ledger.dispatch_id(self.id)
    }
}

pub struct PreparedCall<T> {
    reservation: Reservation,
    authorize: Option<Arc<dyn Fn() -> Result<(), DelegationError> + Send + Sync>>,
    invoke: Mutex<Option<Box<dyn FnOnce() -> Result<T, DelegationError> + Send>>>,
}

impl<T> PreparedCall<T> {
    pub(crate) fn new(
        reservation: Reservation,
        authorize: Option<Arc<dyn Fn() -> Result<(), DelegationError> + Send + Sync>>,
        invoke: Box<dyn FnOnce() -> Result<T, DelegationError> + Send>,
    ) -> Self {
        Self {
            reservation,
            authorize,
            invoke: Mutex::new(Some(invoke)),
        }
    }

    pub fn reservation(&self) -> Reservation {
        self.reservation.clone()
    }

    pub fn release(&self) -> Result<(), DelegationError> {
        self.reservation.release()
    }

    pub fn dispatch(&self) -> Result<T, DelegationError> {
        if !self.reservation.is_pending() {
            return Err(DelegationError::reservation());
        }
        if let Some(authorize) = &self.authorize {
            if let Err(error) = authorize() {
                if self.reservation.is_pending() {
                    let _ = self.reservation.release();
                }
                return Err(error);
            }
        }
        self.reservation.dispatch_budget()?;
        let function = self
            .invoke
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .take()
            .ok_or_else(DelegationError::reservation)?;
        function()
    }
}
