# Fortran Weather Simulation Verification

An AI-native Fortran reference application for weather-model verification. The
agent computes bias and RMSE over a fixed forecast/observation fixture and drafts
a review-only verification. Forecast publication is denied.

## Workflow

1. The operator requests verification of the fixed `wx-100` simulation.
2. The agent calls `read_weather_simulation`; Fortran computes bias and RMSE.
3. The agent calls `draft_weather_verification` and returns a `draft_only`
   verification with `forecast_writes=0`.
4. A direct `publish_forecast`/other tool is denied. A different run id is denied
   before reading; a source failure returns `WEATHER_SOURCE_UNAVAILABLE` after one
   read.

## Run

From the repository root:

```bash
python language/fortran/application/weather-simulation-review/run.py
```

Expected: `Fortran weather simulation review: passed (review-only)`.

## Limits

- Fixed six-sample forecast/observation fixture and deterministic model.
- No real numerical weather prediction, ensemble calibration, uncertainty
  validation, live provider, forecast database, publication, production identity,
  or operational warning claim.
- Reference application source only; not portfolio acceptance.
