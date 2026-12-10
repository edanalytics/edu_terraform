# `edu-snowflake` module: object reference

This document lists every Snowflake object that `modules/edu-snowflake` creates. It groups them by category, shows how they relate, and explains what each one is for. The Databricks counterpart is documented in [`edu-databricks/README.md`](../edu-databricks/README.md).
- [Overview](#overview)
- [Inputs and providers](#inputs-and-providers)
- [Object inventory (counts)](#object-inventory-counts)
- [1. Databases](#1-databases)
- [2. Schemas](#2-schemas)
- [3. Tables](#3-tables)
- [4. File formats](#4-file-formats)
- [5. Warehouses](#5-warehouses)
- [6. Roles](#6-roles)
- [7. Service users](#7-service-users)
- [8. Grants: privileges to roles](#8-grants-privileges-to-roles)
- [9. Grants: role hierarchy and user assignment](#9-grants-role-hierarchy-and-user-assignment)
- [Outputs](#outputs)

---

## Overview

The module sets up a standard **ELT layout** for EDU in a Snowflake account, repeated for every environment in `var.environments` (by default `prod` and `dev`):

- **Airflow** loads raw Ed-Fi data into a `RAW` database using a `LOADER_*` role and a `LOADING_*` warehouse.
- **dbt** reads `RAW` and builds models in an `ANALYTICS` database using a `TRANSFORMER_*` role and a `TRANSFORMING_*` warehouse.
- **District analysts** read `ANALYTICS` using a `DISTRICT_ANALYST` role and the shared `DISTRICT_AD_HOC` warehouse.

Access follows Snowflake's recommended **access-role / functional-role** pattern:

- **Access roles** (`DB_<db>_R`, `DB_<db>_RW`) hold the object privileges on a single database.
- **Functional roles** (`LOADER_*`, `TRANSFORMER_*`, `*DISTRICT_ANALYST`) are made up of access roles and are what users actually run as.

```mermaid
flowchart LR
    subgraph Users
        AF["LOADER_AIRFLOW_{env}<br/><i>service user</i>"]
        DBT["TRANSFORMER_DBT_{env}<br/><i>service user</i>"]
        HUM[("human analysts<br/><i>not created here</i>")]
    end

    subgraph Functional roles
        LR["LOADER_{env}"]
        TR["TRANSFORMER_{env}"]
        DA["{prefix}DISTRICT_ANALYST"]
    end

    subgraph Access roles
        RAWRW["DB_{prefix}RAW_RW"]
        RAWR["DB_{prefix}RAW_R"]
        ANRW["DB_{prefix}ANALYTICS_RW"]
        ANR["DB_{prefix}ANALYTICS_R"]
    end

    subgraph Databases
        RAW[("{prefix}RAW")]
        AN[("{prefix}ANALYTICS")]
    end

    subgraph Warehouses
        LWH{{"LOADING_{env}"}}
        TWH{{"TRANSFORMING_{env}"}}
        AHWH{{DISTRICT_AD_HOC}}
    end

    AF --> LR
    DBT --> TR
    HUM -. granted manually .-> DA

    LR --> RAWRW
    TR --> RAWR
    TR --> ANRW
    DA --> ANR

    RAWRW -- read/write --> RAW
    RAWR -- read --> RAW
    ANRW -- read/write --> AN
    ANR -- read --> AN

    LR -- usage --> LWH
    TR -- usage --> TWH
    DA -- usage, monitor --> AHWH
```

---

## Inputs and providers

### Variables (`variables.tf`)

| Variable | Type | Purpose |
|---|---|---|
| `snowflake_profile` | `string` | Declared but **not referenced** in the module body. |
| `environments` | `list(object({name, prefix, suffix}))` | Each entry produces one copy of almost every object below. |

Default `environments`:

| `name` | `prefix` | `suffix` | Example names produced |
|---|---|---|---|
| `prod` | `""` | `_prod` | `RAW`, `ANALYTICS`, `LOADER_PROD`, `DB_RAW_R` |
| `dev` | `dev_` | `_dev` | `DEV_RAW`, `DEV_ANALYTICS`, `LOADER_DEV`, `DB_DEV_RAW_R` |

- `prefix` goes **in front of** database-scoped names (databases, access roles, district analyst role).
- `name` / `suffix` goes **after** environment-scoped names (warehouses, functional roles, users). The module uses `name` in some places and `suffix` in others, so it assumes `suffix == "_" + name`.

All object names go through `upper()`, so they are created as unquoted, uppercase identifiers.

### Provider aliases (`providers.tf`)

The module requires four aliased `snowflakedb/snowflake` (>= 1.0.0) providers and uses two of them:

| Alias | Used for |
|---|---|
| `snowflake.sysadmin` | Databases, schemas, tables, warehouses, file formats (objects owned by `SYSADMIN`) |
| `snowflake.securityadmin` | Roles, users, all grants |
| `snowflake.useradmin` | Required, not used |
| `snowflake.accountadmin` | Required, not used |

---

## Object inventory (counts)

`E` = number of environments (2 by default).

| Category | Terraform resource(s) | Per env | Global | Default total (E=2) |
|---|---|---:|---:|---:|
| Databases | `snowflake_database` ×2 | 2 | – | 4 |
| Schemas | `snowflake_schema` ×2 | 2 | – | 4 |
| Tables | `snowflake_table` ×4 | 4 | – | 8 |
| File formats | `snowflake_file_format` ×2 | 2 | – | 4 |
| Warehouses | `snowflake_warehouse` ×3 | 2 | 1 | 5 |
| Roles | `snowflake_account_role` ×7 | 7 | – | 14 |
| Service users | `snowflake_service_user` ×2 | 2 | – | 4 |
| **Snowflake objects** | | **21** | **1** | **43** |
| Privilege grants | `snowflake_grant_privileges_to_account_role` ×21 | 39 | – | 78 |
| Role/user grants | `snowflake_grant_account_role` ×9 | 8 | 1 | 17 |
| **Grant resources** | | **47** | **1** | **95** |
| **All Terraform resources** | | | | **138** |

---

## 1. Databases

Provider: `sysadmin`. One of each per environment.

| Resource | Snowflake name | Retention | Purpose |
|---|---|---|---|
| `edu_raw_databases` | `<PREFIX>RAW` | 14 days | Landing zone for raw data pulled from Ed-Fi APIs and other sources |
| `edu_analytics_databases` | `<PREFIX>ANALYTICS` | 1 day | dbt output: staging, warehouse and mart models |

`data_retention_time_in_days` sets how long Time Travel keeps old versions of data. `RAW` keeps **14 days**, so raw loads can be recovered or replayed after a bad load. `ANALYTICS` keeps **1 day** to hold down storage costs, since dbt can rebuild it from `RAW`.

The module only creates schemas in `RAW`. dbt creates schemas in `ANALYTICS` at run time, which is why the `_RW` roles get `CREATE SCHEMA` (see [§8](#8-grants-privileges-to-roles)).

---

## 2. Schemas

Provider: `sysadmin`. Created inside each `<PREFIX>RAW` database.

| Resource | Snowflake name | Purpose |
|---|---|---|
| `edu_raw_edfi3_schemas` | `<PREFIX>RAW.EDFI3` | Raw JSON from Ed-Fi Suite 3 ODS/APIs; holds the template and metadata tables below |
| `edu_raw_util_schemas` | `<PREFIX>RAW.UTIL` | Meant to hold stages. The module creates **no stages**; they are expected to be added elsewhere. |

Each `RAW` database also has the default `PUBLIC` schema, which Snowflake creates automatically. The module puts its file formats there.

```mermaid
flowchart TB
    subgraph RAW["{PREFIX}RAW (database)"]
        direction TB
        subgraph EDFI3["EDFI3 (schema)"]
            T1[_TEMPLATE_TABLE]
            T2[_DESCRIPTORS]
            T3[_DELETES]
            T4[_META_CHANGE_VERSIONS]
        end
        subgraph UTIL["UTIL (schema)"]
            S1[/"(stages, created elsewhere)"/]
        end
        subgraph PUBLIC["PUBLIC (schema, auto-created)"]
            F1[JSON_DEFAULT]
            F2[CSV_DEFAULT]
        end
    end
    subgraph AN["{PREFIX}ANALYTICS (database)"]
        X[/"(schemas created by dbt)"/]
    end
```

---

## 3. Tables

Provider: `sysadmin`. All live in `<PREFIX>RAW.EDFI3`. Columns are defined once in `locals` and reused through `dynamic "column"` blocks. A `DEFAULT` is emitted only for columns that declare one.

### Ed-Fi resource-shaped tables

`_TEMPLATE_TABLE`, `_DESCRIPTORS` and `_DELETES` share the same column set (`local.template_columns`):

| Column | Type | Default | Meaning |
|---|---|---|---|
| `FILENAME` | `STRING` | | Source file the row was loaded from |
| `FILE_ROW_NUMBER` | `INT` | | Row number within that file |
| `TENANT_CODE` | `STRING` | | Ed-Fi tenant (for example, a district or state) |
| `API_YEAR` | `INT` | | Ed-Fi API school year |
| `PULL_DATE` | `DATE` | | Date of the extract |
| `PULL_TIMESTAMP` | `TIMESTAMP_NTZ` | | Timestamp of the extract |
| `NAME` | `STRING` | | Ed-Fi resource or descriptor name |
| `ODS_VERSION` | `STRING` | | Ed-Fi ODS version |
| `DATA_MODEL_VERSION` | `STRING` | | Ed-Fi data model version |
| `V` | `VARIANT` | | The raw JSON record |
| `IS_SIDELOADED` | `BOOLEAN` | `FALSE` | Row was loaded outside the normal API pull (added for EDU 0.7.0) |

| Table | Role |
|---|---|
| `_TEMPLATE_TABLE` | Structural template. Per-resource raw tables are cloned or created `LIKE` it by the loader. |
| `_DESCRIPTORS` | Single landing table for all Ed-Fi descriptor records |
| `_DELETES` | Landing table for records pulled from Ed-Fi `/deletes` endpoints |

### Change-version tracking

`_META_CHANGE_VERSIONS` uses `local.mcv_columns`. It records the Ed-Fi change-version high-water mark for each pull so loads can be incremental.

| Column | Type | Default | Meaning |
|---|---|---|---|
| `TENANT_CODE` | `STRING` | | Ed-Fi tenant |
| `API_YEAR` | `INT` | | API school year |
| `NAME` | `STRING` | | Resource name |
| `IS_DELETES` | `BOOLEAN` | | Whether the entry tracks the `/deletes` feed |
| `PULL_DATE` | `DATE` | | Date of the pull |
| `PULL_TIMESTAMP` | `TIMESTAMP_NTZ` | | Timestamp of the pull |
| `MAX_VERSION` | `INT` | | Highest change version pulled |
| `IS_ACTIVE` | `BOOLEAN` | | Whether this is the current high-water mark |
| `IS_SIDELOADED` | `BOOLEAN` | `FALSE` | Pull was sideloaded (EDU 0.7.0) |

---

## 4. File formats

Provider: `sysadmin`. Created in `<PREFIX>RAW.PUBLIC`, one of each per environment.

| Resource | Snowflake name | Settings |
|---|---|---|
| `edu_json_file_formats` | `JSON_DEFAULT` | `TYPE=JSON`, `COMPRESSION=AUTO`, `STRIP_NULL_VALUES=TRUE`, `STRIP_OUTER_ARRAY=FALSE`, `ALLOW_DUPLICATE=FALSE`, `ENABLE_OCTAL=FALSE`, `IGNORE_UTF8_ERRORS=FALSE` |
| `edu_csv_file_formats` | `CSV_DEFAULT` | `TYPE=CSV`, `SKIP_HEADER=1`, `FIELD_OPTIONALLY_ENCLOSED_BY='"'` |

These are the default formats for `COPY INTO` loads from stages.

---

## 5. Warehouses

Provider: `sysadmin`. All warehouses share `AUTO_SUSPEND=60`, `AUTO_RESUME=TRUE`, `INITIALLY_SUSPENDED=TRUE` and `STATEMENT_TIMEOUT_IN_SECONDS=14400` (4 hours).

| Resource | Snowflake name | Scope | Size | Used by |
|---|---|---|---|---|
| `edu_loading_warehouses` | `LOADING_<ENV>` | per env | `SMALL` (`XSMALL` if env name is `test`) | `LOADER_<ENV>` / Airflow |
| `edu_transforming_warehouses` | `TRANSFORMING_<ENV>` | per env | `MEDIUM` | `TRANSFORMER_<ENV>` / dbt |
| `edu_district_ad_hoc_warehouse` | `DISTRICT_AD_HOC` | **global (one)** | `SMALL` | every `*DISTRICT_ANALYST` role |

Keeping loading, transforming and ad-hoc workloads on separate warehouses isolates them from each other and makes costs easy to attribute in Snowflake's metering views.

---

## 6. Roles

Provider: `securityadmin`. All are account roles, created once per environment.

### Access roles (privileges on one database)

| Resource | Snowflake name | Grants on its database |
|---|---|---|
| `raw_r_roles` | `DB_<PREFIX>RAW_R` | USAGE on db + schemas; SELECT on tables/views; USAGE on stages and file formats |
| `raw_rw_roles` | `DB_<PREFIX>RAW_RW` | USAGE + CREATE SCHEMA on db; ALL on schemas, tables and views; USAGE on stages and file formats |
| `analytics_r_roles` | `DB_<PREFIX>ANALYTICS_R` | USAGE on db + schemas; SELECT on tables/views |
| `analytics_rw_roles` | `DB_<PREFIX>ANALYTICS_RW` | USAGE + CREATE SCHEMA on db; ALL on schemas, tables and views |

### Functional roles (what people and services run as)

| Resource | Snowflake name | Made up of | Warehouse | Assigned to |
|---|---|---|---|---|
| `loader_roles` | `LOADER_<ENV>` | `DB_<PREFIX>RAW_RW` | `LOADING_<ENV>` (USAGE) | `LOADER_AIRFLOW_<ENV>`, `SYSADMIN` |
| `transformer_roles` | `TRANSFORMER_<ENV>` | `DB_<PREFIX>RAW_R`, `DB_<PREFIX>ANALYTICS_RW` (+ `DB_RAW_R` for dev) | `TRANSFORMING_<ENV>` (USAGE) | `TRANSFORMER_DBT_<ENV>`, `SYSADMIN` |
| `district_analyst_role` | `<PREFIX>DISTRICT_ANALYST` | `DB_<PREFIX>ANALYTICS_R` | `DISTRICT_AD_HOC` (USAGE, MONITOR) | nobody; grant to human users outside this module |

---

## 7. Service users

Provider: `securityadmin`. Both are `snowflake_service_user` resources (`TYPE=SERVICE`: no password, key-pair auth only).

| Resource | Snowflake name | Default role | Default warehouse | Default namespace |
|---|---|---|---|---|
| `edu_airflow_users` | `LOADER_AIRFLOW_<ENV>` | `LOADER_<ENV>` | `LOADING_<ENV>` | `<PREFIX>RAW` |
| `edu_dbt_users` | `TRANSFORMER_DBT_<ENV>` | `TRANSFORMER_<ENV>` | `TRANSFORMING_<ENV>` | `<PREFIX>ANALYTICS` |

Both have `lifecycle { ignore_changes = [rsa_public_key, rsa_public_key_2] }`. An Airflow key-rotation DAG manages the RSA public keys, so Terraform will not revert or overwrite them.

---

## 8. Grants: privileges to roles

All use `snowflake_grant_privileges_to_account_role` with the `securityadmin` provider. "All" grants cover objects that exist when you apply; "future" grants cover objects created later. The module creates both for every pairing.

### Account-object grants (databases and warehouses)

| Resource | Privileges | On | To role |
|---|---|---|---|
| `usage_on_raw_to_db_raw_r` | USAGE | DATABASE `<PREFIX>RAW` | `DB_<PREFIX>RAW_R` |
| `usage_create_schema_on_raw_to_db_raw_rw` | USAGE, CREATE SCHEMA | DATABASE `<PREFIX>RAW` | `DB_<PREFIX>RAW_RW` |
| `usage_on_analytics_to_db_analytics_r` | USAGE | DATABASE `<PREFIX>ANALYTICS` | `DB_<PREFIX>ANALYTICS_R` |
| `usage_create_schema_on_analytics_to_db_analytics_rw` | USAGE, CREATE SCHEMA | DATABASE `<PREFIX>ANALYTICS` | `DB_<PREFIX>ANALYTICS_RW` |
| `loading_wh_usage_to_loader` | USAGE | WAREHOUSE `LOADING_<ENV>` | `LOADER_<ENV>` |
| `transforming_wh_usage_to_transformer` | USAGE | WAREHOUSE `TRANSFORMING_<ENV>` | `TRANSFORMER_<ENV>` |
| `wh_usage_to_district_analyst` | USAGE, MONITOR | WAREHOUSE `DISTRICT_AD_HOC` | `<PREFIX>DISTRICT_ANALYST` |

### Schema grants

| Resource | Privileges | On | To role |
|---|---|---|---|
| `usage_on_all_schemas_raw_to_db_raw_r` | USAGE | all schemas in `<PREFIX>RAW` | `DB_<PREFIX>RAW_R` |
| `usage_on_future_raw_to_db_raw_r` | USAGE | future schemas in `<PREFIX>RAW` | `DB_<PREFIX>RAW_R` |
| `usage_on_all_schemas_analytics_to_db_analytics_r` | USAGE | all schemas in `<PREFIX>ANALYTICS` | `DB_<PREFIX>ANALYTICS_R` |
| `usage_on_future_analytics_to_db_analytics_r` | USAGE | future schemas in `<PREFIX>ANALYTICS` | `DB_<PREFIX>ANALYTICS_R` |
| `all_on_all_schemas_raw_to_db_raw_rw` | ALL | all schemas in `<PREFIX>RAW` | `DB_<PREFIX>RAW_RW` |
| `all_on_future_raw_to_db_raw_rw` | ALL | future schemas in `<PREFIX>RAW` | `DB_<PREFIX>RAW_RW` |
| `all_on_all_schemas_analytics_to_db_analytics_rw` | ALL | all schemas in `<PREFIX>ANALYTICS` | `DB_<PREFIX>ANALYTICS_RW` |
| `all_on_future_analytics_to_db_analytics_rw` | ALL | future schemas in `<PREFIX>ANALYTICS` | `DB_<PREFIX>ANALYTICS_RW` |

### Schema-object grants (built with `setproduct`)

These four resources expand over `prefix × {raw, analytics} × {TABLES, VIEWS}`, so each makes **4 grants per environment**. The `for_each` key looks like `dev_-raw-TABLES` (prod: `-raw-TABLES`).

| Resource | Privileges | On | To role |
|---|---|---|---|
| `read_all_grants` | SELECT | all TABLES / VIEWS in db | `DB_<PREFIX><DB>_R` |
| `read_future_grants` | SELECT | future TABLES / VIEWS in db | `DB_<PREFIX><DB>_R` |
| `write_all_grants` | ALL | all TABLES / VIEWS in db | `DB_<PREFIX><DB>_RW` |
| `write_future_grants` | ALL | future TABLES / VIEWS in db | `DB_<PREFIX><DB>_RW` |

These two expand over `prefix × {r, rw} × {STAGES, FILE FORMATS}`, **4 grants per environment**, and apply to the **RAW database only**:

| Resource | Privileges | On | To role |
|---|---|---|---|
| `usage_all_stages_file_formats_grants` | USAGE | all STAGES / FILE FORMATS in `<PREFIX>RAW` | `DB_<PREFIX>RAW_R`, `DB_<PREFIX>RAW_RW` |
| `usage_future_stages_file_formats_grants` | USAGE | future STAGES / FILE FORMATS in `<PREFIX>RAW` | `DB_<PREFIX>RAW_R`, `DB_<PREFIX>RAW_RW` |

### Privilege matrix (one environment)

| | `RAW` db | `RAW` schemas | `RAW` tables/views | `RAW` stages/file formats | `ANALYTICS` db | `ANALYTICS` schemas | `ANALYTICS` tables/views |
|---|---|---|---|---|---|---|---|
| `DB_RAW_R` | USAGE | USAGE | SELECT | USAGE | | | |
| `DB_RAW_RW` | USAGE, CREATE SCHEMA | ALL | ALL | USAGE | | | |
| `DB_ANALYTICS_R` | | | | | USAGE | USAGE | SELECT |
| `DB_ANALYTICS_RW` | | | | | USAGE, CREATE SCHEMA | ALL | ALL |

---

## 9. Grants: role hierarchy and user assignment

All use `snowflake_grant_account_role` with the `securityadmin` provider.

| Resource | Grants role | To | Scope |
|---|---|---|---|
| `db_raw_rw_to_loader` | `DB_<PREFIX>RAW_RW` | role `LOADER_<ENV>` | per env |
| `db_raw_r_to_transformer` | `DB_<PREFIX>RAW_R` | role `TRANSFORMER_<ENV>` | per env |
| `db_analytics_rw_to_transformer` | `DB_<PREFIX>ANALYTICS_RW` | role `TRANSFORMER_<ENV>` | per env |
| `db_analytics_r_to_district_analyst` | `DB_<PREFIX>ANALYTICS_R` | role `<PREFIX>DISTRICT_ANALYST` | per env |
| `db_raw_r_to_transformer_dev` | `DB_RAW_R` (prod) | role `TRANSFORMER_DEV` | **global (hardcoded)** |
| `loader_to_sysadmin` | `LOADER_<ENV>` | role `SYSADMIN` | per env |
| `transformer_to_sysadmin` | `TRANSFORMER_<ENV>` | role `SYSADMIN` | per env |
| `loader_to_loader_airflow` | `LOADER_<ENV>` | user `LOADER_AIRFLOW_<ENV>` | per env |
| `transformer_to_transformer_dbt` | `TRANSFORMER_<ENV>` | user `TRANSFORMER_DBT_<ENV>` | per env |

`db_raw_r_to_transformer_dev` lets dev dbt runs **read production raw data** while still writing only to `DEV_ANALYTICS`. Developers can then build against real data without being able to change prod analytics.

Granting the functional roles to `SYSADMIN` keeps them in the system role hierarchy, so `SYSADMIN` (and `ACCOUNTADMIN` above it) can manage objects these roles create.

### Full role hierarchy (default `prod` + `dev`)

```mermaid
flowchart BT
    %% users
    UAP([LOADER_AIRFLOW_PROD]):::user
    UAD([LOADER_AIRFLOW_DEV]):::user
    UTP([TRANSFORMER_DBT_PROD]):::user
    UTD([TRANSFORMER_DBT_DEV]):::user

    %% functional roles
    LP[LOADER_PROD]:::func
    LD[LOADER_DEV]:::func
    TP[TRANSFORMER_PROD]:::func
    TD[TRANSFORMER_DEV]:::func
    DAP[DISTRICT_ANALYST]:::func
    DAD[DEV_DISTRICT_ANALYST]:::func

    %% access roles
    RRWP[DB_RAW_RW]:::access
    RRP[DB_RAW_R]:::access
    ARWP[DB_ANALYTICS_RW]:::access
    ARP[DB_ANALYTICS_R]:::access
    RRWD[DB_DEV_RAW_RW]:::access
    RRD[DB_DEV_RAW_R]:::access
    ARWD[DB_DEV_ANALYTICS_RW]:::access
    ARD[DB_DEV_ANALYTICS_R]:::access

    SYS[SYSADMIN]:::sys

    %% role -> parent role (arrow points to the role that receives the grant)
    RRWP --> LP
    RRP --> TP
    ARWP --> TP
    ARP --> DAP

    RRWD --> LD
    RRD --> TD
    ARWD --> TD
    ARD --> DAD
    RRP -. prod raw read for dev .-> TD

    LP --> SYS
    LD --> SYS
    TP --> SYS
    TD --> SYS

    %% role -> user
    LP --> UAP
    LD --> UAD
    TP --> UTP
    TD --> UTD

    classDef user fill:#eef,stroke:#557
    classDef func fill:#efe,stroke:#575
    classDef access fill:#ffe,stroke:#775
    classDef sys fill:#fee,stroke:#755
```

Arrows point from the granted role to the role or user that receives it.

> The `*DISTRICT_ANALYST` roles are **not** granted to `SYSADMIN` or to any user by this module.

---

## Outputs

`outputs.tf` exposes each object-creating resource (the full `for_each` map) so callers can use them in `depends_on` or reference attributes:

| Output | Resource |
|---|---|
| `raw_databases` | `snowflake_database.edu_raw_databases` |
| `analytics_databases` | `snowflake_database.edu_analytics_databases` |
| `raw_edfi3_schemas` | `snowflake_schema.edu_raw_edfi3_schemas` |
| `raw_util_schemas` | `snowflake_schema.edu_raw_util_schemas` |
| `loading_warehouses` | `snowflake_warehouse.edu_loading_warehouses` |
| `transforming_warehouses` | `snowflake_warehouse.edu_transforming_warehouses` |
| `district_ad_hoc_warehouse` | `snowflake_warehouse.edu_district_ad_hoc_warehouse` |
| `json_file_formats` | `snowflake_file_format.edu_json_file_formats` |
| `csv_file_formats` | `snowflake_file_format.edu_csv_file_formats` |
| `raw_r_roles` / `raw_rw_roles` | `snowflake_account_role.raw_r_roles` / `raw_rw_roles` |
| `analytics_r_roles` / `analytics_rw_roles` | `snowflake_account_role.analytics_r_roles` / `analytics_rw_roles` |
| `loader_roles` / `transformer_roles` | `snowflake_account_role.loader_roles` / `transformer_roles` |
| `district_analyst_role` | `snowflake_account_role.district_analyst_role` |
| `airflow_users` / `dbt_users` | `snowflake_service_user.edu_airflow_users` / `edu_dbt_users` |

Tables and grants are **not** exported.

---

