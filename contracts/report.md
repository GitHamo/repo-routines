# Run report

End every run with a short final message in exactly this shape. It is shown in the Actions log
(and in the run summary when the project enables `report.step_summary`).

```
ROLE · REPO · DATE
Handled: <items and what you did, e.g. "#12 ready, #15 needs-info (no steps to reproduce)">
Skipped: <items and why, or "none">
Problems: <anything that blocked you, failed, or needs a human, or "none">
```

The auditor adds a line `Focus: <the focus of this audit>` after the first one, and always uses the full shape.

If there was nothing to do, the whole report is: `ROLE · REPO · DATE: nothing to do.`

Do not describe your reasoning step by step. Do not include secrets, tokens or environment values.
