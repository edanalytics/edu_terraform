# `edu-databricks` module: object reference

This document lists every Databricks object that `modules/edu-databricks` creates. It groups them by category, shows how they relate, and explains what each one is for. The module is the Databricks (Unity Catalog) counterpart of [`edu-snowflake`](../edu-snowflake/README.md).

- [Overview](#overview)
- [Inputs and providers](#inputs-and-providers)
- [Object inventory (counts)](#object-inventory-counts)
- [1. Catalogs](#1-catalogs)
- [2. Schemas](#2-schemas)
- [3. Tables](#3-tables)
- [4. SQL warehouses](#4-sql-warehouses)
- [5. Groups (roles)](#5-groups-roles)
- [6. Service principals](#6-service-principals)
- [7. Unity Catalog grants](#7-unity-catalog-grants)
- [8. Group memberships (role hierarchy)](#8-group-memberships-role-hierarchy)
- [9. Workspace assignments](#9-workspace-assignments)
- [10. Warehouse permissions](#10-warehouse-permissions)

- [Outputs](#outputs)

---

## Overview

The module sets up a standard **ELT layout** for EDU in a Databricks account and workspace with Unity Catalog, repeated for every environment in `var.environments` (by default `prod` and `dev`):

- **Airflow** loads raw Ed-Fi data into a `raw` catalog using the `loader_*` group and a `loading_*` SQL warehouse.
- **dbt** reads `raw` and builds models in an `analytics` catalog using the `transformer_*` group and a `transforming_*` SQL warehouse.
- **District analysts** read `analytics` using a `district_analyst` group and the shared `district_ad_hoc` SQL warehouse.

Snowflake roles become **Databricks account groups**. The access-role / functional-role pattern carries over through **group nesting**:

- **Access groups** (`db_<catalog>_r`, `db_<catalog>_rw`) hold Unity Catalog privileges on a single catalog.
- **Functional groups** (`loader_*`, `transformer_*`, `*district_analyst`) are made **members** of access groups and inherit their privileges. Functional groups are what service principals and people belong to, and they're the groups assigned to the workspace.

```mermaid
flowchart LR
    subgraph Principals
        AF["loader_airflow_{env}<br/><i>service principal</i>"]
        DBT["transformer_dbt_{env}<br/><i>service principal</i>"]
        HUM[("human analysts<br/><i>not created here</i>")]
    end

    subgraph Functional groups
        LR["loader_{env}"]
        TR["transformer_{env}"]
        DA["{prefix}district_analyst"]
    end

    subgraph Access groups
        RAWRW["db_{prefix}raw_rw"]
        RAWR["db_{prefix}raw_r"]
        ANRW["db_{prefix}analytics_rw"]
        ANR["db_{prefix}analytics_r"]
    end

    subgraph Catalogs
        RAW[("{prefix}raw")]
        AN[("{prefix}analytics")]
    end

    subgraph SQL warehouses
        LWH{{"loading_{env}"}}
        TWH{{"transforming_{env}"}}
        AHWH{{"district_ad_hoc"}}
    end

    AF --> LR
    DBT --> TR
    HUM -. added manually .-> DA

    LR --> RAWRW
    TR --> RAWR
    TR --> ANRW
    DA -. prod only .-> ANR

    RAWRW -- ALL PRIVILEGES --> RAW
    RAWR -- read --> RAW
    ANRW -- ALL PRIVILEGES --> AN
    ANR -- read --> AN

    LR -- CAN_USE --> LWH
    TR -- CAN_USE --> TWH
    DA -- CAN_USE --> AHWH
```

---

## Inputs and providers

### Variables (`variables.tf`)

| Variable | Type | Purpose |
|---|---|---|
| `environments` | `list(object({name, prefix, suffix}))` | Each entry produces one copy of almost every object below |
| `workspace_id` | `string` | Workspace that groups are assigned to (`databricks_mws_permission_assignment`) |
| `storage_location` | `string` | Cloud storage path used as `storage_root` (managed storage) for **every** catalog |

Default `environments`:

| `name` | `prefix` | `suffix` | Example names produced |
|---|---|---|---|
| `prod` | `""` | `_prod` | `raw`, `analytics`, `loader_prod`, `db_raw_r`, `district_analyst` |
| `dev` | `dev_` | `_dev` | `dev_raw`, `dev_analytics`, `loader_dev`, `db_dev_raw_r`, `dev_district_analyst` |

- `prefix` goes **in front of** catalog-scoped names (catalogs, access groups, district analyst group).
- `suffix` goes **after** functional group names. `name` is used for warehouses and service principals (`loading_${name}`, `loader_airflow_${name}`).

Names are lowercase; Unity Catalog stores identifiers in lowercase.

Several resources also use the **map keys `"prod"` and `"dev"` directly**, so the module assumes environments with those names exist.

### Providers (`providers.tf`)

The module needs `databricks/databricks` **pinned to `1.85.0`** with two aliases. It also **declares the provider blocks itself**, with hardcoded CLI profiles:

| Alias | Profile | Level | Used for |
|---|---|---|---|
| `databricks.account` | `ACCOUNT` | Account console | Groups, service principals, group memberships, workspace assignments |
| `databricks.workspace` | `DEFAULT` | Workspace | Catalogs, schemas, tables, SQL warehouses, UC grants, warehouse permissions |

Groups and service principals are created at the **account level**, so they're available to Unity Catalog and can be assigned to workspaces.

---

## Object inventory (counts)

`E` = number of environments (2 by default).

| Category | Terraform resource(s) | Per env | Global | Default total (E=2) |
|---|---|---:|---:|---:|
| Catalogs | `databricks_catalog` ×2 | 2 | – | 4 |
| Schemas | `databricks_schema` ×2 | 2 | – | 4 |
| Tables | `databricks_sql_table` ×4 | 4 | – | 8 |
| SQL warehouses | `databricks_sql_endpoint` ×3 | 2 | 1 | 5 |
| Groups | `databricks_group` ×8 | 7 | 1 | 15 |
| Service principals | `databricks_service_principal` ×2 | 2 | – | 4 |
| **Databricks objects** | | **19** | **2** | **40** |
| UC grants | `databricks_grant` ×4 | 4 | – | 8 |
| Group memberships | `databricks_group_member` ×9 | 7 | 2 | 16 |
| Workspace assignments | `databricks_mws_permission_assignment` ×4 | 3 | 1 | 7 |
| Warehouse permissions | `databricks_permissions` ×3 | 2 | 1 | 5 |
| **Access resources** | | **16** | **4** | **36** |
| **All Terraform resources** | | | | **76** |

Databricks needs far fewer grant resources than Snowflake (36 vs 95). Unity Catalog privileges granted on a catalog **inherit** to every current and future schema, table and view in it, so separate "all" and "future" grants aren't needed.

---

## 1. Catalogs

Provider: `workspace`. One of each per environment.

| Resource | Name | Storage root | Purpose |
|---|---|---|---|
| `edu_raw_catalogs` | `{prefix}raw` | `var.storage_location` | Landing zone for raw data pulled from Ed-Fi APIs and other sources |
| `edu_analytics_catalogs` | `{prefix}analytics` | `var.storage_location` | dbt output: staging, warehouse and mart models |

No `owner` is set, so the catalogs are owned by whoever runs `apply`. No Delta retention properties are set either, so the Delta defaults apply.

The module only creates schemas in `raw`. dbt creates schemas in `analytics` at run time, which `ALL PRIVILEGES` (includes `CREATE SCHEMA`) allows.

---

## 2. Schemas

Provider: `workspace`. Created inside each `{prefix}raw` catalog.

| Resource | Name | Purpose |
|---|---|---|
| `edu_raw_edfi3_schemas` | `{prefix}raw.edfi3` | Raw JSON from Ed-Fi Suite 3 ODS/APIs; holds the template and metadata tables below |
| `edu_raw_util_schemas` | `{prefix}raw.util` | Meant to hold stages. In Databricks those would be **volumes**; the module creates none. |

Unity Catalog also creates a `default` schema (and `information_schema`) in each catalog. The module doesn't use them.

```mermaid
flowchart TB
    subgraph RAW["{prefix}raw (catalog)"]
        direction TB
        subgraph EDFI3["edfi3 (schema)"]
            T1[_template_table]
            T2[_descriptors]
            T3[_deletes]
            T4[_meta_change_versions]
        end
        subgraph UTIL["util (schema)"]
            S1[/"(volumes, created elsewhere)"/]
        end
        subgraph DEF["default (schema, auto-created)"]
            D1[/"(unused)"/]
        end
    end
    subgraph AN["{prefix}analytics (catalog)"]
        X[/"(schemas created by dbt)"/]
    end
```

---

## 3. Tables

Provider: `workspace`. All are **managed Delta tables** (`table_type = "MANAGED"`) in `{prefix}raw.edfi3`. Columns are defined once in `locals` and reused through `dynamic "column"` blocks.

`databricks_sql_table` runs its DDL **on a SQL warehouse**. Each table sets `warehouse_id` to that environment's `loading_{env}` warehouse, so the warehouses are created (and briefly started) before any tables.

### Ed-Fi resource-shaped tables

`_template_table`, `_descriptors` and `_deletes` share the same column set (`local.template_columns`):

| Column | Type | Meaning |
|---|---|---|
| `filename` | `STRING` | Source file the row was loaded from |
| `file_row_number` | `INT` | Row number within that file |
| `tenant_code` | `STRING` | Ed-Fi tenant (for example, a district or state) |
| `api_year` | `INT` | Ed-Fi API school year |
| `pull_date` | `DATE` | Date of the extract |
| `pull_timestamp` | `TIMESTAMP_NTZ` | Timestamp of the extract |
| `name` | `STRING` | Ed-Fi resource or descriptor name |
| `ods_version` | `STRING` | Ed-Fi ODS version |
| `data_model_version` | `STRING` | Ed-Fi data model version |
| `v` | `VARIANT` | The raw JSON record (needs a runtime that supports `VARIANT`: serverless SQL or DBR 15.3+) |
| `is_sideloaded` | `BOOLEAN` | Row was loaded outside the normal API pull (added for EDU 0.7.0). **No default**; Snowflake defaults it to `FALSE`. |

| Table | Role |
|---|---|
| `_template_table` | Structural template. Per-resource raw tables are created from it by the loader. |
| `_descriptors` | Single landing table for all Ed-Fi descriptor records |
| `_deletes` | Landing table for records pulled from Ed-Fi `/deletes` endpoints |

### Change-version tracking

`_meta_change_versions` uses `local.mcv_columns`. It records the Ed-Fi change-version high-water mark for each pull so loads can be incremental.

| Column | Type | Meaning |
|---|---|---|
| `tenant_code` | `STRING` | Ed-Fi tenant |
| `api_year` | `INT` | API school year |
| `name` | `STRING` | Resource name |
| `is_deletes` | `BOOLEAN` | Whether the entry tracks the `/deletes` feed |
| `pull_date` | `DATE` | Date of the pull |
| `pull_timestamp` | `TIMESTAMP_NTZ` | Timestamp of the pull |
| `max_version` | `INT` | Highest change version pulled |
| `is_active` | `BOOLEAN` | Whether this is the current high-water mark |
| `is_sideloaded` | `BOOLEAN` | Pull was sideloaded (EDU 0.7.0). **No default.** |

---

## 4. SQL warehouses

Provider: `workspace`. All are **serverless** (`enable_serverless_compute = true`), single-cluster (`min_num_clusters = max_num_clusters = 1`), with `auto_stop_mins = 10`. No statement timeout or tags are set.

| Resource | Name | Scope | Size | Used by |
|---|---|---|---|---|
| `edu_loading_warehouses` | `loading_{env}` | per env | `Small` | `loader_{env}` / Airflow; also runs this module's table DDL |
| `edu_transforming_warehouses` | `transforming_{env}` | per env | `Small` | `transformer_{env}` / dbt |
| `edu_district_ad_hoc_warehouse` | `district_ad_hoc` | **global (one)** | `X-Small` | every `*district_analyst` group |

---

## 5. Groups (roles)

Provider: `account`. All are **account-level groups** with `databricks_sql_access = true` and `workspace_access = true`. Those flags take effect once the group is assigned to a workspace (see [§9](#9-workspace-assignments)).

### Access groups (privileges on one catalog)

| Resource | Name | Privileges on its catalog |
|---|---|---|
| `raw_r_roles` | `db_{prefix}raw_r` | `USE CATALOG`, `USE SCHEMA`, `SELECT` |
| `raw_rw_roles` | `db_{prefix}raw_rw` | `ALL PRIVILEGES` |
| `analytics_r_roles` | `db_{prefix}analytics_r` | `USE CATALOG`, `USE SCHEMA`, `SELECT` |
| `analytics_rw_roles` | `db_{prefix}analytics_rw` | `ALL PRIVILEGES` |

### Functional groups (what people and services belong to)

| Resource | Name | Member of (inherits from) | Warehouse | Members |
|---|---|---|---|---|
| `loader_roles` | `loader_{env}` | `db_{prefix}raw_rw` | `loading_{env}` (CAN_USE) | `loader_airflow_{env}`, `sysadmin` |
| `transformer_roles` | `transformer_{env}` | `db_{prefix}raw_r`, `db_{prefix}analytics_rw` (+ `db_raw_r` for dev) | `transforming_{env}` (CAN_USE) | `transformer_dbt_{env}`, `sysadmin` |
| `district_analyst_role` | `{prefix}district_analyst` | `db_analytics_r` (**prod only**, see [caveats](#observations-and-caveats)) | `district_ad_hoc` (CAN_USE) | none; add human users outside this module |

### Admin group

| Resource | Name | Purpose |
|---|---|---|
| `sysadmin_role` | `sysadmin` | Stand-in for Snowflake's built-in `SYSADMIN`. It is made a member of every `loader_*` and `transformer_*` group, so it inherits their access. It doesn't own any objects. |

---

## 6. Service principals

Provider: `account`. Both have `databricks_sql_access = true` and `workspace_access = true`.

| Resource | Name | Functional group |
|---|---|---|
| `edu_airflow_users` | `loader_airflow_{env}` | `loader_{env}` |
| `edu_dbt_users` | `transformer_dbt_{env}` | `transformer_{env}` |

The module creates **no credentials** (OAuth secrets or tokens); manage those outside Terraform. The service principals aren't assigned to the workspace directly. They get workspace access through their functional group.

---

## 7. Unity Catalog grants

`databricks_grant` with the `workspace` provider. Each resource manages **one principal's** privileges on one catalog; other principals' grants on the same catalog are left alone. Privileges granted on a catalog inherit to all current and future schemas, tables, views and volumes in it.

| Resource | Catalog | Principal | Privileges |
|---|---|---|---|
| `usage_on_raw_to_db_raw_r` | `{prefix}raw` | `db_{prefix}raw_r` | `USE CATALOG`, `USE SCHEMA`, `SELECT` |
| `all_on_raw_to_db_raw_rw` | `{prefix}raw` | `db_{prefix}raw_rw` | `ALL PRIVILEGES` |
| `usage_on_analytics_to_db_analytics_r` | `{prefix}analytics` | `db_{prefix}analytics_r` | `USE CATALOG`, `USE SCHEMA`, `SELECT` |
| `all_on_analytics_to_db_analytics_rw` | `{prefix}analytics` | `db_{prefix}analytics_rw` | `ALL PRIVILEGES` |

`ALL PRIVILEGES` covers every privilege except `MANAGE` and `EXTERNAL USE SCHEMA`. That includes `CREATE SCHEMA/TABLE/VOLUME/FUNCTION/MODEL`, `MODIFY`, `READ/WRITE VOLUME` and `REFRESH`.

### Privilege matrix (one environment)

| | `raw` catalog | `analytics` catalog |
|---|---|---|
| `db_raw_r` | USE CATALOG, USE SCHEMA, SELECT | |
| `db_raw_rw` | ALL PRIVILEGES | |
| `db_analytics_r` | | USE CATALOG, USE SCHEMA, SELECT |
| `db_analytics_rw` | | ALL PRIVILEGES |

---

## 8. Group memberships (role hierarchy)

`databricks_group_member` with the `account` provider. `member_id` is added to `group_id` and **inherits** everything `group_id` is granted. That makes these the equivalent of Snowflake's `GRANT ROLE <group_id> TO ROLE <member_id>`. Every membership uses real resource IDs, so dependencies are implicit.

| Resource | Group (privileges from) | Member (inherits) | Scope |
|---|---|---|---|
| `db_raw_rw_to_loader` | `db_{prefix}raw_rw` | `loader_{env}` | per env |
| `db_raw_r_to_transformer` | `db_{prefix}raw_r` | `transformer_{env}` | per env |
| `db_analytics_rw_to_transformer` | `db_{prefix}analytics_rw` | `transformer_{env}` | per env |
| `db_raw_r_to_transformer_dev` | `db_raw_r` (prod) | `transformer_dev` | **global, keys `["prod"]`/`["dev"]` hardcoded** |
| `db_analytics_r_to_district_analyst` | `db_analytics_r` (prod) | `district_analyst` (prod) | **global, key `["prod"]` hardcoded** |
| `loader_to_sysadmin` | `loader_{env}` | `sysadmin` | per env |
| `transformer_to_sysadmin` | `transformer_{env}` | `sysadmin` | per env |
| `loader_to_loader_airflow` | `loader_{env}` | SP `loader_airflow_{env}` | per env |
| `transformer_to_transformer_dbt` | `transformer_{env}` | SP `transformer_dbt_{env}` | per env |

`db_raw_r_to_transformer_dev` lets dev dbt runs **read production raw data** while still writing only to `dev_analytics`.

### Full hierarchy (default `prod` + `dev`)

```mermaid
flowchart BT
    UAP([loader_airflow_prod]):::user
    UAD([loader_airflow_dev]):::user
    UTP([transformer_dbt_prod]):::user
    UTD([transformer_dbt_dev]):::user

    LP[loader_prod]:::func
    LD[loader_dev]:::func
    TP[transformer_prod]:::func
    TD[transformer_dev]:::func
    DAP[district_analyst]:::func
    DAD[dev_district_analyst]:::func

    RRWP[db_raw_rw]:::access
    RRP[db_raw_r]:::access
    ARWP[db_analytics_rw]:::access
    ARP[db_analytics_r]:::access
    RRWD[db_dev_raw_rw]:::access
    RRD[db_dev_raw_r]:::access
    ARWD[db_dev_analytics_rw]:::access
    ARD[db_dev_analytics_r]:::access

    SYS[sysadmin]:::sys

    RRWP --> LP
    RRP --> TP
    ARWP --> TP
    ARP --> DAP

    RRWD --> LD
    RRD --> TD
    ARWD --> TD
    RRP -. prod raw read for dev .-> TD

    LP --> SYS
    LD --> SYS
    TP --> SYS
    TD --> SYS

    LP --> UAP
    LD --> UAD
    TP --> UTP
    TD --> UTD

    classDef user fill:#eef,stroke:#557
    classDef func fill:#efe,stroke:#575
    classDef access fill:#ffe,stroke:#775
    classDef sys fill:#fee,stroke:#755
```

Arrows point from the group that holds the privileges to the member that inherits them.

> `dev_district_analyst` has **no catalog access** (`db_dev_analytics_r` has no members). It can sign in to the workspace and use `district_ad_hoc`, but it can't read any data.

---

## 9. Workspace assignments

`databricks_mws_permission_assignment` with the `account` provider. Account-level groups must be assigned to a workspace before their members can log in or use SQL there. Every assignment uses `permissions = ["USER"]` on `var.workspace_id`.

| Resource | Principal | Scope |
|---|---|---|
| `loader_group_workspace_access` | each `loader_{env}` | per env (keyed by display name) |
| `transformer_group_workspace_access` | each `transformer_{env}` | per env (keyed by display name) |
| `district_analyst_workspace_access` | each `{prefix}district_analyst` | per env (keyed by display name) |
| `sysadmin_workspace_access` | `sysadmin` | global |

The `db_*` access groups aren't assigned. They only carry Unity Catalog privileges, which don't depend on workspace assignment. Service principals get workspace access through their functional group.

---

## 10. Warehouse permissions

`databricks_permissions` with the `workspace` provider. Each resource is **authoritative for the warehouse's whole access list**: any permission on that warehouse not declared here is removed on apply.

| Resource | Warehouse | Group(s) | Level |
|---|---|---|---|
| `loading_wh_usage_to_loader` | `loading_{env}` | `loader_{env}` | `CAN_USE` |
| `transforming_wh_usage_to_transformer` | `transforming_{env}` | `transformer_{env}` | `CAN_USE` |
| `wh_usage_to_district_analyst` | `district_ad_hoc` | **every** `{prefix}district_analyst` (one `dynamic "access_control"` block per env) | `CAN_USE` |

Because these resources control the whole list, anyone granted warehouse access in the UI (for example, an extra analyst group) loses it on the next `apply`. Add such grants here instead.

---

## Outputs

`outputs.tf` exposes each object-creating resource (the full `for_each` map) so callers can use them in `depends_on` or reference attributes:

| Output | Resource |
|---|---|
| `raw_catalogs` | `databricks_catalog.edu_raw_catalogs` |
| `analytics_catalogs` | `databricks_catalog.edu_analytics_catalogs` |
| `raw_edfi3_schemas` | `databricks_schema.edu_raw_edfi3_schemas` |
| `raw_util_schemas` | `databricks_schema.edu_raw_util_schemas` |
| `loading_warehouses` | `databricks_sql_endpoint.edu_loading_warehouses` |
| `transforming_warehouses` | `databricks_sql_endpoint.edu_transforming_warehouses` |
| `district_analyst_warehouse` | `databricks_sql_endpoint.edu_district_ad_hoc_warehouse` |
| `raw_r_roles` / `raw_rw_roles` | `databricks_group.raw_r_roles` / `raw_rw_roles` |
| `analytics_r_roles` / `analytics_rw_roles` | `databricks_group.analytics_r_roles` / `analytics_rw_roles` |
| `loader_roles` / `transformer_roles` | `databricks_group.loader_roles` / `transformer_roles` |
| `district_analyst_role` | `databricks_group.district_analyst_role` (a map per env) |
| `sysadmin_role` | `databricks_group.sysadmin_role` |
| `airflow_users` / `dbt_users` | `databricks_service_principal.edu_airflow_users` / `edu_dbt_users` |

Tables, grants, memberships and permissions are **not** exported.

