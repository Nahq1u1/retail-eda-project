# Retail Review Analytics and Order Processing

**Database Systems · CSCI-GA.2433-001 · Curtis Yuan and Yanhong Di**

The project connects text feedback to an omnichannel retail checkout. A new review triggers a refit of the Part III sentiment pipeline and a transactional update to MySQL. An associate can publish advice for a later quote. A completed sale preserves the model and case identifiers.

## Project files

| Folder | Contents |
| --- | --- |
| Part1 | Conceptual model in draw.io and PNG, modeling report |
| Part2 | MySQL logical schema, optimization, sample data, EER, raw data lake files, Azure and Workbench screenshots and report |
| Part3 | Physical SQL scripts 01–08, data, ML programs, notebooks, model, outputs, diagrams, screenshots and report |
| Part4 | Web application, ingestion worker, migration 09, verification SQL 10, tests, diagrams and execution evidence |

Part2/data_lake_files/raw holds the original reviews, support chats and product image sample. The curated file reviews_clean.csv is in Part3/data, together with the trained model in Part3/results. Account details are removed from the cloud screenshots. The demo only needs the review branch. The Part IV Word report is the separate course submission.

## Quick start

Tested with Python 3.12, MySQL Community Server 8.4.13, Flask 3.1.3, PyMySQL, SQLAlchemy 2.0.59, pandas 2.2.3, scikit-learn 1.8.0 and joblib 1.5.3. Use the pinned environment for the serialized model. The project requires a trusted local machine. Use sample data only. Payments and shipping are simulated.

**Mac with Oracle MySQL installed in /usr/local/mysql.** From the extracted project folder, run `zsh Start_Mac.command`. This creates a local Python environment if needed and starts a separate MySQL data directory in Part4/state. It uses a private Unix socket, no MySQL TCP listener and no connection to an existing server. The first dependency installation needs internet access. Open [the demo](http://127.0.0.1:5050/) and use Control-C to stop. Run the same command later to keep working with the local demo data. Set PORT to another value if necessary. Set DEMO_PYTHON to an existing Python executable with these requirements to reuse it.

**Existing development MySQL server.** Use a new course schema and a local database user allowed to create the schema, tables, views, indexes, routines and temporary tables and read and write its data. On Mac or Linux:

```sh
cd Part4
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
export DB_HOST=127.0.0.1 DB_PORT=3306 DB_USER=root DB_NAME=retail_p4_demo
printf 'MySQL password: '
stty -echo
read -r DB_PASSWORD
stty echo
printf '\n'
export DB_PASSWORD
python init_db.py
python app.py
```

On Windows, install Python 3.12 and MySQL 8 and use PowerShell. Put your own MySQL password in the fourth line.

```powershell
cd Part4
py -3.12 -m venv .venv
.venv\Scripts\python.exe -m pip install -r requirements.txt
$env:DB_PASSWORD = "your MySQL password"
$env:DB_USER = "root"
$env:DB_NAME = "retail_p4_demo"
.venv\Scripts\python.exe init_db.py
.venv\Scripts\python.exe app.py
```

MySQL on Windows stores table names in lowercase. db.py matches the names without case, so the same code works on every system.

Open [the demo](http://127.0.0.1:5050/). Run `python app.py` by itself for subsequent launches after setting the same connection variables. For socket access set DB_SOCKET to the absolute socket path. The app binds to loopback. Each restart creates a new signing key unless APP_SECRET is set. Reopen old forms after restarting.

**Protect existing databases.** Use only the Part IV initializer to start this demo. It removes legacy schema switching and database reset statements, creates a fresh retail_p4_ database and refuses an existing name. Original script 01 in the archive drops the old retail_eda database if run directly. Do not run the old scripts manually on a working database. If installation is interrupted, choose a new DB_NAME and a fresh file area. MySQL DDL is not a single reversible transaction.

## Reproduce the report

1. A fresh catalog has three demonstration SKUs priced at $68, $82.50 and $96. These are fictional offers for mapped public product IDs. The 22,641 Part III predictions cover 1,179 clothing IDs. Three Part II examples are separate.
2. In **Add review**, use ID `fit-001`, product 1055, two stars, No and the exact text in [the event file](Part4/examples/fit-001.json). Submit once and allow a few seconds for the model. Alternatively run `python pipeline.py --add examples/fit-001.json` from Part4 with the same database settings. Check **Model runs** for 22,642 scored reviews. Reusing an identical event does not refit.
3. In **Review desk** read the case, enter an associate name and publish a neutral note about checking the waist measurement. Dismissing a case leaves the advice unchanged. The system never changes a price based on sentiment.
4. In **Catalog**, request two units of 1055 for pickup with EDIT10. The demo applies a 10% promotion during 2026–2035 and an illustrative 8% tax after discount. Expect $132.19. Try **Test decline** to exercise rollback. Generate another quote and use **Place demo order**. Open **Orders** to verify the price, affected stock, run and advice. Delivery uses the sample customer address, an $8 fee and a simulated tracking number.
5. For database evidence, select the demo schema in MySQL and run [10_validate.sql](Part4/sql/10_validate.sql). The expected results are in [mysql_validation.txt](Part4/evidence/mysql_validation.txt). Timings, plans and generated IDs can vary. The [evidence folder](Part4/evidence) includes all seven browser captures and the integration test log.

## Review event contract and recovery

- `app.py` polls every 30 seconds by default. POLL_SECONDS=0 disables automatic polling. The intake form and **Check inbox** can still trigger synchronization. For a standalone worker use `python pipeline.py --watch 30`.
- The default lake root is `Part4/state/<DB_NAME>`. P4_LAKE can point to a dedicated alternative. Use one lake per database. The inbox is `raw/reviews/<event_id>.json`. File names must match lowercase IDs of 1 to 48 letters, digits or hyphens. Write externally prepared files with an atomic rename once complete.
- Each JSON object must have exactly five fields as in the example. Clothing ID is a string in ProductSourceMap, rating an integer 1–5, recommended a Boolean and text 8–4,000 trimmed characters. The demo catalog exposes three of the 1,179 mapped IDs. An accepted event is immutable. Restore an edited or missing accepted file from backup. Move an invalid unaccepted file outside the inbox, correct its fields and retry. One invalid input pauses the whole batch.
- New inputs use the previous verified classifier for the initial label. The refit preserves the original held-out text groups. Every publication writes a model and score file under `curated/<source hash>/`, updates the existing MySQL predictions, checks the Part III counts and refreshes ProductReviewSummary. The original CSV and joblib files must retain their exact bytes. The source row pointer remains stable. ModelRun and the versioned score snapshot identify each set of predictions.
- The database commit is the publication boundary. Failed attempts can leave unreferenced files which a retry can replace. Do not edit published artifacts. Keep the database, project-controlled binaries and local lake together when backing up or restoring. Only load the trusted model supplied with this project.
- The demo automatically promotes structurally valid refits. The fixed holdout is for observation. A production release needs independent validation and approval gates, authentication, authorization and retention controls. The local demo has a single trusted operator and no live Azure dependency.

## Automated tests

Run in Part4 on a separate fresh database with the development server settings. Stop other workers pointed at the test schema. Each run needs a new name beginning with retail_p4_test. Leave P4_LAKE unset to keep the test area independent.

```sh
export DB_NAME=retail_p4_test_01
unset P4_LAKE
python init_db.py
python -m unittest discover -s tests -v
```

The 11 integration tests cover projected reads, repeat ingestion, grouped holdout isolation, checkout idempotency, stock rollback, simulated delivery, competing checkouts, invalid forms, input mutation, publication rollback and recovery, and unknown product IDs. They use real InnoDB transactions. See [the test run](Part4/evidence/tests.txt). The same 11 tests were repeated on MySQL 8.0.46 with lower_case_table_names set to 0 and to 1, which is the Windows default. See [the repeated runs](Part4/evidence/tests_table_names.txt).

## Data provenance

The public Women’s E-Commerce Clothing Reviews data, preprocessing, model selection, weak labels and historic Azure run are documented in the Part II and Part III reports. New demo texts and prices are examples. The Python modules in Part3 reproduce the earlier project and have their own requirements. The Part IV quick start uses the saved model and files directly. Never run a Part III training command over the original results directory when using the Part IV demo.
