---
name: amex-reconciliation
description: |
  Reconcile an American Express statement PDF against a QuickBooks
  reconciliation print-out and report exactly which transactions are missing,
  duplicated or mis-signed. Use for any month-end bookkeeping pass where the two
  documents are the Amex statement and the QuickBooks "reconcileAccount" PDF.
---

# Amex vs QuickBooks reconciliation

Kerby's bookkeeping is filed as `~/dev/bookkeeping/amex/<year>/<mon>/` with two
PDFs per month: the Amex statement (`YYYY-MM-DD.pdf`, closing date) and the
QuickBooks reconciliation print (one row per ledger entry, columns
`Date | Type | Ref no. | Payee | Memo | Charge (USD) | Payment (USD) | Status`).

## Run this first

```sh
~/dev/bookkeeping/bin/reconcile-statement.py <amex>.pdf <qb>.pdf [--json] [--quiet]
```

Exit status is meaningful: **0** = fully reconciled, **1** = differences found,
**2** = parse or validation failure. On exit 2 **do not report anything** — the
statement was not read completely and any "missing" list would be wrong.

Requires poppler's `pdftotext`. It is not installed on this box; the script
re-invokes itself through `nix shell nixpkgs#poppler-utils` automatically (the
attribute is `poppler-utils`, **not** `poppler_utils` — nixpkgs renamed it).

## How it works, and why each step matters

1. **Extract with exact glyph coordinates** — `pdftotext -bbox-layout`. Not
   `-layout`, not ghostscript.
2. **Rebuild rows by clustering words on y** (tolerance 3 pt). poppler emits each
   cell of a visual row as its own `<line>`, so a single transaction's date,
   description and amount can arrive as three separate lines. Trusting `<line>`
   silently drops every row that is laid out that way.
3. **Amex sign comes from the `-$` marker**, not from which section the row is in
   — charges print as `$188.20`, payments/credits as `-$320.00`. This avoids
   needing to detect the "Payments and Credits" vs "New Charges" boundaries.
4. **QuickBooks charge-vs-payment comes from which amount column the value is
   right-aligned to**, with the two column edges read from the document's own
   header (`Charge (USD)` / `Payment (USD)`), so a different page size or zoom
   still parses.
5. **Both sides are self-validated before matching**: the sum of parsed Amex
   charges and credits is compared against the statement's printed
   `Total New Charges` and `Total Payments and Credits`. A mismatch aborts.
6. **Match on exact amount + sign**, breaking ties among equal amounts by payee
   similarity, then assert the arithmetic identity
   `sum(QB) - sum(Amex) == sum(extras) - sum(missing)`.

That identity catches bookkeeping errors in the matcher; the printed-total check
catches parser errors. Both have to hold before a difference is reportable.

## The statement has more than one template, and four money buckets

The layout varies month to month: **Jan 2024** was the verbose one (each
transaction spans several lines, amounts in a right-hand column), **Feb 2024**
was compact (one transaction per line, amount inline in the description). The
y-clustering parser handles both, but the *totals* are where they differ:

- **New Charges, Payments/Credits, Fees and Interest are four separate
  subtotals.** The Account Total adds all of them. So the expected charge total
  is `Total New Charges + Total Fees for this Period + Total Interest Charged for
  this Period` — not `Total New Charges` alone.
- A **late fee lands in Fees, not New Charges** (Feb 2024: `$39.00`, which is
  exactly why the first run failed validation by +39.00). Jan 2024 had fees of
  `$0.00`, which is why the same code passed there.
- **`DISTRIBUTION OF PAYMENT` is an offsetting pair** — a `CREDIT -$X` and a
  `DEBIT +$X` — moving money between the Pay In Full and Pay Over Time buckets.
  It is printed in the detail but **excluded from every printed subtotal**, and
  it nets to zero. Validate *without* it, and never report the unrecorded half as
  a bookkeeping gap.
- **Check the statement against its own arithmetic** before believing anything:
  `Previous Balance - Payments/Credits + New Charges + Fees = New Balance`.

QuickBooks sometimes carries **only one side** of a distribution pair (Feb 2024
recorded the `-$5.21` credit and not the `+$5.21` debit). That looks like a
missing entry but is not a transaction — the script tags such rows
`_(internal reallocation, safe to ignore)_`.

## The traps that actually cost time

- **Never eyeball the Amex PDF.** Its text layer splits descriptions and amounts
  into separate blocks on the pages that use a different template, so naive
  extraction mispairs every amount. It produced a phantom "extra 184.40" during
  the first manual pass; the coordinate parser showed only 4 of them exist.
- **`gs -sDEVICE=txtwrite` does not preserve columns** (proportional metrics), so
  fixed-offset slicing drifts row to row.
- **`pdftotext -layout` drifts too** on rows with long descriptions — the value
  slides left. Fine for reading, unsafe for parsing amounts.
- **Validation must be against the statement's own printed totals**, otherwise a
  dropped page looks exactly like 40 missing transactions.

## What is NOT a missing transaction

Do not report these as gaps — they are dating/coding artefacts that leave the
amounts matched:

- **Transaction date vs posting date.** Amex prints the transaction date; the
  QuickBooks entry carries the posting date. Offsets of 1–3 days are normal.
  Only offsets of a week or more are worth flagging.
- **Type mis-coding.** A charge recorded in QuickBooks as `CC Bill Payment` is
  still a match by amount. Worth a note, never a "missing item".
- **Charge appears on a much earlier trade date on the statement.** Amex re-bills
  previously disputed or declined items; the statement total still only ties with
  them included, so they belong to the period and the QuickBooks date is simply
  wrong.
- **New charges dated on the closing date.** Items that post on the closing date
  may land on the *following* statement. If a QuickBooks entry has neither a
  statement counterpart nor an obvious error, say it most likely belongs to the
  next period rather than calling it a duplicate or an error. (Feb 2024: two
  entries dated 02/14, the closing date, were absent from the statement while a
  third 02/14 entry *was* present — the cut is a point in time, not a rule.)

  **This is now verified, not inferred.** Amex dates a rolled-over charge with its
  original transaction date, so it appears on the next statement unchanged:

  | Entered in QB | Amount | Found on |
  |---|---:|---|
  | AplPay FINEARTS, 01/16/24 | $6.00 | Feb statement, dated 01/16/24 |
  | AplPay FINEARTS, 01/16/24 | $10.97 | Feb statement, dated 01/16/24 |
  | TST* CAFE AMERICANO, 02/14/24 | $112.14 | Mar statement, dated 02/14/24 |
  | SUNPASS, 02/14/24 | $10.00 | Mar statement, dated 02/14/24 |

  So **confirm a closing-date extra by grepping the next month's statement for
  the exact amount** — one command settles it. Once the following statement
  exists, never leave a closing-date item as "unexplained".
- **One half of a `DISTRIBUTION OF PAYMENT` pair.** Internal, nets to zero, and
  not a bookkeeping error.

## Reporting

Lead with the four totals (items / charges / credits for each side) and the net
delta, then two tables — `Missing from QuickBooks` and
`On the QuickBooks sheet but not on the statement` — with date, payee/description
and signed amount. State the delta identity (`extra 16.97 - missing 1.18 = 18.15
net`) so the reader can check it without redoing the work.

Then add a short section for material non-blocking discrepancies (a charge dated
34 days early, a credit typed as a bill payment) and say plainly which ones
change nothing.

Kerby prefers no emojis, exact figures, and an explicit statement of what was
verified versus inferred. Where the parser could not determine something (e.g. a
payee truncated to `AplPay FINEAR…` **in the PDF itself**), say so rather than
guessing the merchant.

## If the script fails

Exit 2 always prints the reason. The two likely ones:

- `Amex charges X != printed total Y` — the parser missed a page or a row
  template. Diff the parsed items against the statement page by page; do not
  weaken the check to make it pass.
- `QuickBooks header row ... not found` — the print is not a `reconcileAccount`
  export, or the column labels changed. Read the header line and adapt
  `parse_qb`.

## Layout convention

Keep the script at `~/dev/bookkeeping/bin/reconcile-statement.py` and the PDFs in
`amex/<year>/<mon>/`. `~/dev/bookkeeping` is a plain directory tree, not a git
repo, so nothing here is version-controlled — copy the script out if it ever
needs to survive a wipe.
