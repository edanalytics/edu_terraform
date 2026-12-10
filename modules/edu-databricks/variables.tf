# SPDX-FileCopyrightText: 2022 Education Analytics
# SPDX-License-Identifier: MPL-2.0

variable environments {
    type = list(object({
        name = string
        prefix = string
        suffix = string
    }))
    default = [
        {
            name = "prod"
            prefix = ""
            suffix = "_prod"
        },
        {
            name = "dev"
            prefix = "dev_"
            suffix = "_dev"
        }
    ]
}
variable workspace_id {
    type = string
}
variable storage_location {
    type = string
}
# Per-deployment SQL warehouse settings. Anything not given here keeps the template default
# (see `warehouse_defaults` in `main.tf`). Keys: "loading_<env>", "transforming_<env>"
# (e.g. "transforming_prod"), and "district_ad_hoc".
# warehouse_overrides = {
#   transforming_prod = {
#     cluster_size     = "Medium"
#     max_num_clusters = 3          # scale out under concurrent load
#     auto_stop_mins   = 5
#   }
# }
# Removing an override later returns that setting to the template default.
variable warehouse_overrides {
    type = map(object({
        cluster_size     = optional(string)
        min_num_clusters = optional(number)
        max_num_clusters = optional(number)
        auto_stop_mins   = optional(number)
    }))
    default  = {}
    nullable = false

    validation {
        condition = alltrue([for w in values(var.warehouse_overrides) : contains([
            "2X-Small", "X-Small", "Small", "Medium", "Large", "X-Large", "2X-Large", "3X-Large", "4X-Large",
        ], coalesce(w.cluster_size, "Small"))])
        error_message = "cluster_size must be a Databricks SQL warehouse size (case-sensitive): \"2X-Small\", \"X-Small\", \"Small\", \"Medium\", \"Large\", \"X-Large\", \"2X-Large\", \"3X-Large\" or \"4X-Large\"."
    }
    validation {
        condition     = alltrue([for w in values(var.warehouse_overrides) : coalesce(w.auto_stop_mins, 1) >= 1])
        error_message = "auto_stop_mins must be at least 1 minute for serverless warehouses."
    }
    validation {
        condition = alltrue([for w in values(var.warehouse_overrides) :
            coalesce(w.min_num_clusters, 1) >= 1 &&
            coalesce(w.min_num_clusters, 1) <= coalesce(w.max_num_clusters, 1)
        ])
        error_message = "min_num_clusters must be at least 1 and no more than max_num_clusters (set max_num_clusters when raising min_num_clusters)."
    }
}
