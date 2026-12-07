# Evidence for an analysis

Every analysis must expose a confidence index using insufficient, low, moderate, and high evidence grades, with inspectable reasons. The grade summarizes evidence quality. The direct full-history numeric method and its grade criteria are documented below.

## Interpretation constraints

Confidence summarizes support for an analysis's result. Keep it distinct from the association's magnitude, practical importance, and any claim of causation. Distinguish an uncertain estimate from a precise estimate close to zero; detecting no association does not automatically imply strong evidence of absence. A p-value or its complement is not the probability that the association is true. See the [ASA statement on p-values](https://www.amstat.org/asa/files/pdfs/P-ValueStatement.pdf).

Successive daily observations can be dependent. Uncertainty estimates and evidence assessments must account for dependence rather than treating each day as independent information. See [Medrano, Kheddar, and Ramdani's physiological time-series research](https://pmc.ncbi.nlm.nih.gov/articles/PMC11752447/).

An on-demand Discover search compares many candidate relationships. Assessing a selected result as though it were the only comparison overstates evidence. Account for that selection before suggesting a candidate. Saved candidates use the same result and refresh contract as manually configured analyses. See [Simmons, Nelson, and Simonsohn (2011)](https://doi.org/10.1177/0956797611417632).

## Evidence that should be inspectable

- The measured association and its uncertainty.
- Dates, overlapping coverage, and variation of the selected variables. Source names appear only in Settings.
- Explicit observations, confirmed defaults and missing values. Unconfirmed defaults are missing.
- Selected inputs and whether the model can distinguish their associations.
- Temporal dependence and, when screening discovery candidates, the scope of the search.

Other analysis methods need their own validated evidence criteria.

## Full-history numeric method

This method covers numeric quantities, counts, and Daily Log yes/no fields, ordered ratings, and unordered categories. Apple Health category readings and time-of-day variables stay searchable without a daily analysis model. No preset or special case is used for caffeine or resting heart rate.

1. Put each eligible Health reading in the local calendar day of its end. For inputs only, an interval ending exactly at midnight belongs to the day that just closed. An interval is used whole, never divided or inferred from its duration. Aggregate each field according to its catalog definition (sum, mean, duration-weighted mean, or equivalent sound level). A duration-weighted series uses the arithmetic mean when a day contains only point measurements, and weights positive-duration measurements when they are present. Only finite measurements in the catalog unit are eligible.
2. A Health output is shown on its end day and anchored at the earliest start of the readings included in that day's summary. Its input window is the complete local calendar day before the anchor's local day. A Log output uses the complete day it was recorded for, and both its inputs and output summarize that day. This conservative rule avoids assigning an untimed Log total to behavior before an earlier Health output. For an overnight Health record the input day is consequently based on when the record began, not the wake date. Calendar boundaries follow the analysis time zone and use local days rather than fixed 24-hour durations. Log keeps its stored civil date.
3. For each output day, keep exactly one row if every input has an eligible value for its window. Explicit zero and confirmed defaults qualify. Untouched defaults, later behavior, unread history and unmatched days do not. Report the first and last aligned dates, aligned observation count, days with output, gaps between aligned dates, and the number of aligned days using a confirmed default.
4. Fit ordinary least squares with an intercept, using centered and scaled columns and a reorthogonalized QR factorization. Each numeric slope is in output units per one input unit with the other selected inputs held fixed. Require at least 30 aligned days and 8 rows per fitted parameter including the intercept. Reject effectively constant columns and coefficients that cannot be separated (variance inflation factor above 1,000 or rank deficiency). With one input and both variables numeric, show observed days and a fitted line separately. Charts may omit points on large histories. Fitting never samples the aligned rows.
5. Calculate score-based [Newey–West covariance](https://www.nber.org/papers/t0055) with Bartlett weights for actual calendar-day separations, not row distances. Missing days contribute no score. Residuals no larger than the floating-point roundoff bound on the normalized response are treated as zero, so an exact fit does not appear dependent due only to arithmetic error. For each coefficient use the widest of heteroskedasticity-only and two HAC estimates, with lags L and 2L where L = max(14, floor(4 × (n / 100)^(2/9))). Apply the degrees-of-freedom correction n / (n − p − 1) and the normal 1.96 multiplier to report an approximate 95% interval. This is a conservative sensitivity rule, not protection against arbitrary long dependence, nonstationarity or confounding.

For Daily Log counts, one input unit is one additional recorded item. With a count output, the slope describes the best-fit difference in daily counts, not a rate ratio or a prediction for any individual day. The fit uses raw counts without a log transformation and does not round the estimate. Raw-count linear fits and count-distribution models answer different questions. See [Morrissey and Ruxton's simulation study](https://doi.org/10.1111/2041-210X.13372).

For each selected Daily Log count, at least eight aligned days must differ from its most frequent value. For an output that is mostly zero, eight nonzero aligned days are needed. This minimum variation check is an application heuristic, not protection against influential outliers or a guarantee of interval calibration. A count that never changes is reported separately as having inadequate variation. Neither check treats an unrecorded day as zero.

Evidence grades are application heuristics, not calibrated probabilities. Effective days is the lowest coefficient-level value of n divided by the ratio of robust to heteroskedasticity-only variance, rounded down and bounded to 1…n. Coverage is aligned days divided by the larger of days with output and calendar days between the first and last aligned dates, inclusive. Confirmed share is the fraction of aligned days relying on at least one confirmed default. Relative width is the largest interval half-width scaled to a one-standard-deviation input change and expressed in output standard deviations.

| Grade | Effective days | Coverage | Confirmed share | Relative width |
| --- | ---: | ---: | ---: | ---: |
| High | ≥ 80 | ≥ 80% | ≤ 10% | ≤ 0.25 |
| Moderate | ≥ 30 | ≥ 50% | ≤ 30% | ≤ 0.50 |
| Low | Estimable but below the moderate cutoffs | | | |
| Insufficient | No estimate | | | |

Through the shared session, deterministic fixtures check an exact slope, adjusted slopes for correlated inputs, indistinguishable inputs, explicit zero, confirmed and untouched defaults, sparse and constant data, locked reads, cached history and corrected records. The dependent and near-zero intervals are checked against statsmodels OLS with finite-sample corrected robust covariance at lags 0, 14 and 28 on the same contiguous fixtures. Wider intervals on a persistent series and a supported small slope on a stable series are both expected. These checks do not establish calibration on arbitrary personal histories.

A three-input fixture verifies all three slopes and their intervals against statsmodels OLS and corrected HAC covariance. On the same joint days, the load slope is positive by itself and negative when accounting for intensity and duration. Separate fits verify that a third input equal to the sum of the first two is not identifiable, that a constant input is named, and that days without all three inputs do not count toward the minimum.

A mixed count and quantity fixture verifies both adjusted slopes and their intervals against statsmodels over 320 aligned days, including recorded and confirmed zeros but excluding untouched defaults. A sparse-count fixture checks the same named explanation in either role and verifies the eight-day boundary.

### Yes/no comparisons

A recorded or confirmed Yes contributes 1 and a No contributes 0. Untouched prefills remain missing in either role. Each selected yes/no variable needs at least eight aligned days in each state. A constant field and a field with a rare state have separate explanations.

A yes/no input compares Yes days with No days. For a yes/no output, the linear probability model gives a difference in the chance of Yes, displayed in percentage points. For example, 75% versus 25% gives a 50 percentage point difference. With several inputs, each coefficient is adjusted for the others. For a quantitative input it describes the best-fit difference per input unit over the observed range. The app does not extrapolate daily probabilities from this line.

For a single yes/no pair, the interval includes both the calendar-day robust interval and the [Newcombe two-proportion score interval](https://pubmed.ncbi.nlm.nih.gov/9595617/) (method 10, z = 1.96), bounded to the possible difference of −1 to 1. The score calculation prevents zero-width intervals when all Yes days or all No days have the same outcome. The confidence grade accounts for the wider side of the interval. A yes/no field that changes state only once across the aligned history limits confidence to low because the two states occupy separate periods. This combination is a sensitivity rule with the same dependence limitations as the numeric fit. For other binary-output fits, a zero-width interval leaves uncertainty unavailable.

An 80-day fixture compares 30/40 with 10/40, then 40/40 with 0/40. Its bounds are checked against statsmodels' score and HAC estimates. Adding a correlated numeric input brings the adjusted yes/no contrast from 50 percentage points to zero. The JSON export marks yes/no variables with `isYesNo` and keeps observations and slopes on the 0–1 scale before display conversion.

### Ordered rating comparisons

Ratings use the configured order of their labels, not the spacing or spelling of those labels. On the aligned rows, a level's midrank is the fraction of ratings below it plus half the fraction at the same level. For example, if 50% of days are Low, 30% are Steady and 20% are High, their scores are 0.25, 0.65 and 0.90. Unobserved levels do not change these scores. An untouched default is missing, while a confirmed one counts. Each rating needs at least eight days outside its most common observed level. Constant ratings are reported separately.

The fit uses midranks only for rating columns and keeps the units of other columns. A rating input compares its highest and lowest **observed** levels by multiplying the fitted slope by the difference in their midranks. Other selected inputs are held fixed. A rating output is displayed in percentile points among the aligned days, not in rating steps or as a probability of a particular level. A single-input chart shows the observed pairs with named rating levels and no line interpolating between them.

The approximate 95% interval uses the same calendar-day covariance as the other fits, with day-level scores that also account for changes in the empirical ranks and the endpoint contrast. This matters because treating the estimated ranks as fixed leaves out a source of uncertainty. See [Chetverikov and Wilhelm's rank-regression analysis](https://arxiv.org/abs/2310.15512). A day-weight perturbation changes the fitted coefficient through the regression residuals, the midranks of the outcome and predictors, and the difference between the input's endpoint midranks. The app combines these contributions before measuring covariance. In a two-state comparison (two observed levels or yes/no on both sides), the interval also includes the Newcombe score interval, scaled by the 0.5 midrank difference for a rating output. Other fits with no measurable interval are reported as insufficient. As with yes/no, a field that changes between two values only once limits confidence to low.

An 81-day aligned fixture checks ordered ties and unobserved levels, ranks both variables, and validates the unadjusted and adjusted intervals against numerical day-weight perturbations of an independent weighted least squares fit. These tests check the calculation, not interval calibration on personal histories. In the export, `ratingLevels` lists the labels in order and the matching row and chart values are zero-based label positions. For a rating input, `ratingComparison` stores the low and high observed positions, and the existing `slope` field holds that contrast rather than a per-unit slope. Rating output estimates and bounds are exported before multiplying by 100.

The linear fit can overshoot for a contrast involving a rating and a bounded output. The app declines to report an estimate outside the possible range instead of reporting impossible probability or percentile differences. The single-transition confidence rule covers two observed levels, not arbitrary drift or confounding by changes over time.

### Unordered category comparisons

Categories keep their recorded option IDs and labels. Recorded choices and confirmed defaults count. Unconfirmed defaults do not. At least two categories must occur in the aligned history and each observed category needs at least eight days. The result names the variable that lacks support and shows aligned counts by label, including unobserved configured options. An unobserved option is not a comparison group and does not block the analysis.

An input with *k* observed labels adds *k − 1* indicator columns. The most common aligned category is the reference, with ties broken by label rather than configured order. Each estimate compares one label with the reference, accounting for all other selected inputs. Without other inputs, a numeric output comparison is the difference of the group means. For a category output, fit one indicator (this label versus all the others) per observed label. Each comparison is a best-fit difference in the chance of that label in percentage points, not a rank or a prediction. A quantitative input uses its usual per-unit interpretation. No numeric axis or fitted line implies that the labels have an order. See [statsmodels' treatment coding](https://www.statsmodels.org/stable/contrasts.html).

Intervals use the calendar-day covariance described above. For one discrete input and a binary indicator output, the result also includes the Newcombe score interval when a pair of groups can be compared directly. A category input uses only the named comparison group and reference group for that score interval, not all other labels pooled together. Approximate 95% intervals are per contrast, not simultaneous across all labels. When the input's reference and comparison days occupy separate periods, or an output category indicator changes once, confidence is limited to low. The overall grade uses the fewest effective days and widest standardized interval among the displayed contrasts. For category inputs, the grade considers the full group contrast in output standard deviations so imbalanced group sizes cannot shrink the apparent uncertainty. The result is insufficient if the model cannot separate inputs, estimate uncertainty, or keep a fitted group contrast within its possible range.

An 80-day fixture compares 0/16 with 24/40 (−60 percentage points) and checks the adjusted estimate and interval against statsmodels OLS, HAC and Newcombe. Reordering the same option IDs leaves the comparison unchanged. The JSON export uses zero-based positions into `categoryOptions` only as identity keys, not as measured values. Category estimates include `inputIndex`, and where applicable `categoryComparison` with the group and reference IDs and labels, and `outputCategory` with its ID and label.

## Inspecting a result

The result reports the grade for each evidence criterion and the single-transition limitation when it applies. For each Input it counts Output days whose input window has a value, even if a different Input is missing. Distinct values for each variable are counted only on jointly aligned days.

The headline describes a well-supported small difference when confidence is high and the entire approximate 95% interval lies within ±0.25 observed Output standard deviations. This descriptive cutoff concerns the observed variation, not clinical or practical importance. For quantities and counts the standardized effect uses a one-standard-deviation change in the Input. For category, rating and yes/no Inputs it uses the whole named contrast. Output variation uses the response fitted by the method, including ranks or category indicators where applicable. A wide interval crossing zero leaves the direction uncertain. A result without enough data has no estimate or interval. The session fixtures compare a known slope under narrow and dependence-widened intervals, and verify a precise null and a small contrast in a varying Output.

The result names the Inputs and Output even when no estimate is available. If the variables do not share enough days, it gives the minimum required for that selection. If a column lacks variation, it names the limiting variable. When the Inputs are collinear, it explains that the model cannot separate their associations.

Choose **Export analysis data** on the result screen to save or share a JSON file for the displayed run. It contains personal daily values and dates for the selected variables. Exporting a previous or stale result preserves the pairs originally analyzed.

In format version 1, each chronological row gives the input day, output day, ordered input values, output value, and whether the row used a confirmed default. Civil dates contain year, month and day in the analysis time zone. The input definitions and row values use the same column order. Estimates are in input order and category analyses can have multiple estimates per column, keyed by `inputIndex`. The evidence object contains the four grade inputs and the maximum dependence lag. For a single-input fit, each observed chart point's zero-based id identifies its row in the full dataset.
