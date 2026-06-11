# When "Succeeded" Is a Lie

**Adding per-file observability to a metadata-driven Azure Data Factory pipeline.**

I built a pipeline that copies every file in a data-lake folder into its own SQL table.
One `Get Metadata → ForEach → Copy` loop, and it handles however many files show up. Add
ten more tomorrow and you change nothing. Very satisfying to watch.

Then I dropped a few messy files into the folder, and it fell apart in a way I didn't
expect. This is what happened, why the green checkmark was lying to me, and the roughly 140
lines of JSON that fixed it.

## The setup

The pipeline is the classic dynamic pattern. `Get Metadata` lists the files, `ForEach`
loops over them, and `Copy` writes each one into an auto-created table. No file names
hardcoded anywhere. It's the "right" way to do this, and most tutorials stop here.

What the tutorials don't mention is what happens when a file is bad.

## What went wrong

I loaded the folder with seven CSVs and one Excel file, then ran it. My plan was simple:
the Excel file is the wrong format, it'll fail, and I'll learn how the pipeline handles
that. What I got instead was two failures, for two completely different reasons, and a
pipeline that gave up entirely:

> Six files loaded fine. Two failed. **Pipeline status: Failed.**

Most of the data was sitting in SQL, loaded correctly. The run was bright red. And from the
status alone, I had no way to tell whether one file had hiccuped or the whole thing had
collapsed. That's the problem in one sentence: a dynamic loop turns every file's outcome
into a single pass/fail, and a single failure poisons the lot.

### Failure one: the Excel file (the one I planted)

An `.xlsx` isn't a text file. It's a zip full of XML. So when a CSV reader opened it, it
read the raw zip bytes as if they were rows and columns, grabbed the archive's internal
`[Content_Types].xml` and a pile of binary noise, and tried to build a SQL table named
after them. SQL, reasonably, said no.

The unsettling part isn't that it failed. It's that it got all the way to a `CREATE TABLE`
before anything stopped it. A file that fails loudly is easy. A file that almost works is
how you end up with a table full of garbage and no idea how it got there.

### Failure two: the "clean" CSV (the one I didn't see coming)

The second failure was a file called, with no sense of irony, `spotify_data clean.csv`. The
header said fifteen columns. Row 3744 disagreed, probably a stray comma sitting inside a
field that should've been quoted. No wrong format, no exotic edge case. Just an ordinary CSV
with one bad line three and a half thousand rows deep. This is the failure that actually
shows up at work, and it's invisible until it isn't.

| The Excel file: invalid table name (NULL character) | The "clean" CSV: more columns than defined |
|:---:|:---:|
| ![Excel file error](screenshots/04-error-xlsx.png) | ![Spotify CSV error](screenshots/05-error-spotify-columns.png) |
| `Error 2200` — failure on the Sink side, building a table out of zip bytes | `DelimitedTextMoreColumnsThanDefined` at row 3744, expected 15 columns |

## The fix

I didn't touch the copy logic. The fix lives entirely in how each loop iteration ends.

`Copy` now has two exits and a closer. If it succeeds, a stored procedure logs `SUCCESS`
with the real row count. If it fails, a different call logs `FAILED` with the actual error
message. Catching the failure on that red path is the whole trick: the error gets handled
instead of bubbling up and killing the run. A one-second `Wait` then joins both paths so
every iteration has a clean, successful endpoint, which is what lets the overall pipeline
finish green even when a file inside it didn't.

```mermaid
flowchart LR
    GM["Get Metadata"] --> FE["ForEach<br/>(sequential)"]
    subgraph LOOP ["per file"]
      direction LR
      SV["Set Variable"] --> CP["Copy Data<br/>auto-create table"]
      CP -- "Succeeded" --> LS["logSuccess<br/>SUCCESS + rows_copied"]
      CP -- "Failed" --> LF["logFailure<br/>FAILED + error"]
      LS --> IC["iterationComplete<br/>Wait 1s"]
      LF --> IC
    end
    FE --> LOOP
    LS -.-> LOG[("dbo.pipeline_log")]
    LF -.-> LOG

    classDef core    fill:#1f4e79,stroke:#0d2c47,color:#ffffff,stroke-width:1px;
    classDef good    fill:#1f7a44,stroke:#0e4526,color:#ffffff,stroke-width:1px;
    classDef bad     fill:#c0392b,stroke:#7d1d14,color:#ffffff,stroke-width:1px;
    classDef store   fill:#6c4ba6,stroke:#3f2c66,color:#ffffff,stroke-width:1px;
    classDef closer  fill:#b8860b,stroke:#7a5807,color:#ffffff,stroke-width:1px;

    class GM,FE,SV,CP core;
    class LS good;
    class LF bad;
    class IC closer;
    class LOG store;

    style LOOP fill:#FFF3B0,stroke:#C9A227,stroke-width:1px,color:#1a1a1a;
```

The whole change was **three activities — `logSuccess`, `logFailure`, and the `Wait` — about
143 lines of pipeline JSON**, plus one log table and one stored procedure in a database that
already existed. No new services, no extra infrastructure. Worth pointing out that those
three activities are now roughly 70% of the entire pipeline definition. The part that does
the actual work is small. The part that tells you whether the work succeeded is most of it.
That ratio felt wrong to me at first, and then it felt exactly right.

## The result

Same eight files. Same folder. This time the run came back green, and the log told me the
truth, straight out of `dbo.pipeline_log`:

| file_name | status | rows_copied |
|---|---|---|
| customer.csv | SUCCESS | 205 |
| dataflow-dataset.csv | SUCCESS | 5 |
| euromillions.csv | SUCCESS | 1,906 |
| Student_Performance_Dataset.csv | SUCCESS | 5,000 |
| IndianFlightdata - Sheet1.csv | SUCCESS | 10,683 |
| Exam_Score_Prediction.csv | SUCCESS | 20,000 |
| **spotify_data clean.csv** | **FAILED** | **0** |
| **Fitness_Health_..._Values.xlsx** | **FAILED** | **0** |

Pipeline status: **Succeeded**. Six tables loaded, two failures recorded with the exact
reason for each, and a single `SELECT` answers the one question the run status never could:
did every file actually make it in?

| Before — one bad file sinks the run | After — green run, failures caught | The log behind it |
|:---:|:---:|:---:|
| ![Failed run](screenshots/01-pipeline-failed.png) | ![Succeeded run](screenshots/02-pipeline-succeeded.png) | ![Log table](screenshots/03-pipeline-log.png) |

## What I actually learned

The green checkmark answers "did the run finish?" It does not answer "did my data arrive?"
For a while I'd been treating those as the same question. They're not, and the second one is
the only one anyone downstream cares about.

The most useful column in that log isn't `status`, it's `rows_copied`. A row that says
`SUCCESS, rows_copied = 0` is a failure that learned to smile for the camera, and it's
exactly the kind of thing that slips through unnoticed for days. Catching the loud errors is
table stakes. Catching the quiet zero is the whole reason the log exists.

And the thing that stuck with me most: going dynamic scaled my blind spots right alongside
my throughput. The same loop that lets one pipeline handle any number of files is the loop
that hides which file broke. The logging is just me buying back the visibility I gave away
when I made it clever.

Also, "clean" data is a lie people tell themselves. I planted one bad file and the dataset
handed me a second one for free, 3,744 rows in. Assume every source has a landmine and build
so it goes off where you can see it.

## What I'd do next

This is a learning project, so it's deliberately bare. If I were taking it further:

- **Watch for row-count drift, not just zeros.** A file that loaded 12,000 rows yesterday
  and 400 today throws no error but is clearly broken. The log already has the numbers to
  catch it.
- **Quarantine bad files** into a `/rejected` folder instead of letting them fail on every
  single future run.
- **Validate before copying.** An extension check inside the loop would catch the `.xlsx`
  and log it as `SKIPPED` before it ever touches `Copy`. Stop the bad file early, log
  whatever still gets through.
- **Clean up the table names.** Auto-create cheerfully made a table called
  `[dbo].[spotify_data clean.csv]`, extension and space included. Fine for a demo, not for
  anything real.

## What's in here

| Path | What it is |
|---|---|
| `pipeline/sridatapipeline_with_logging.json` | The full ADF pipeline, with the per-file try-catch logging. |
| `sql/setup_logging.sql` | The `pipeline_log` table and the stored procedure the pipeline calls. |
| `sql/verify_log.sql` | The queries that read the log back, including the silent zero-row check. |
| `screenshots/` | The runs and errors, straight from my own subscription. |

---

*Built while learning Azure Data Engineering. The pipeline is simple on purpose. The lesson
wasn't the ADF buttons, it was the habit: build the loop, then build the thing that tells
you when the loop is lying to you.*