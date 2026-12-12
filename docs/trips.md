# Offline trip register

Python 3.9+ with only the standard library. Run on a trusted host with private
storage, not on the instrument cluster. Keep each import in a separate
`YYYY-MM-DD/` directory under the archive root. The input files are
`f10_*.csv`. Keep the generated report outside this public repository.

```sh
python3 tools/trips_test.py
python3 tools/trips.py "$HOME/logs-live" "$HOME/jly-trips.html"
```

Open the HTML file locally. It works offline and makes no network requests.
Rerun the same command after each import. The complete archive is read again and
the HTML file is replaced atomically. No CSV is modified. If there are no valid
samples, the command fails without replacing the previous report. The output
contains dates, vehicle measurements and observed fault codes. Keep it private.

## How to read the report

- Dates come from import directories. Times come from filenames and are
  approximate. The instrument clock can be wrong. The displayed duration is
  elapsed sample time, including stops and pauses, not driving time.
- The report reconstructs recording sessions, not guaranteed separate journeys.
  A backward timestamp or a clock jump over six hours inside a CSV starts a
  separate segment. Files without a usable date and time stay separate.
- Within an import date the tool orders segments by their first `ts_ms`.
  It joins segments only when their estimated start clocks agree within
  three minutes and either the first row is an exact replay or the elapsed
  gap is at most 15 seconds and the odometer increases by zero or one km.
  Multiple candidates remain separate. Resets with similar clocks and odometer
  readings may be ambiguous. A boot identifier would make grouping definitive.
- Replayed identical CSV rows within a session are counted only once.
  Blank or malformed samples and unsupported files are counted separately.
  The same journey imported on two dates is counted twice.
- Amber bands mark observed intervals between samples over 1.5 seconds,
  regardless of cause. The total is the sum of those full intervals. It
  includes low-rate logging or standby and does not prove a USB fault.
- Traces show peak engine speed and oil temperature per horizontal interval.
  Unavailable DME and EGS samples are omitted from their respective metrics.
  DME codes are the union of observed codes. The report does not determine
  whether a fault is active. No sensor calibration or diagnosis is inferred.

## Engine comparison

Each session is compared with all available samples from the preceding 30
calendar days, excluding its own import date. The number of days represented is
shown. Results are sample-weighted, so higher-frequency logs contribute more.
A dash indicates missing data, not a measured zero.

- STFT and LTFT are medians of nonzero DME correction factors at positive RPM,
  expressed as percentages relative to 1.0.
- Misfire figures are the maximum recorded unsigned counter values per
  cylinder. They are neither sums nor counts of new events.
- For each pressure, take the best-covered band in the current session
  (500 rpm and 10 °C oil temperature, positive requested pressure). Show the
  medians of the actual and requested readings from paired samples, then
  repeat in exactly the same band for the history. Sample counts accompany
  the readings. Neither load nor transient conditions are held constant.
