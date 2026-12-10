# SPDX-FileCopyrightText: 2022 Education Analytics
# SPDX-License-Identifier: MPL-2.0

variable snowflake_profile {
    type = string
}
variable environments {
    type = list(object({
        name    = string
        prefix  = string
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
# Per-deployment warehouse settings. Anything not given here keeps the template default
# (see `warehouse_defaults` in `main.tf`). Keys: "loading_<env>", "transforming_<env>"
# (e.g. "transforming_prod"), and "district_ad_hoc".
# warehouse_overrides = {
#   transforming_prod = {
#     warehouse_size    = "large"
#     max_cluster_count = 3          # multi-cluster requires Enterprise edition
#     scaling_policy    = "ECONOMY"
#     generation        = "2"        # Gen2 is not available in every region
#   }
# }
# Removing an override later returns that setting to the template default (or, where the
# template sets none, to Snowflake's default).
variable warehouse_overrides {
   type = map(object({
       warehouse_size            = optional(string)
       auto_suspend              = optional(number)
       min_cluster_count         = optional(number)
       max_cluster_count         = optional(number)
       scaling_policy            = optional(string)
       generation                = optional(string)
       enable_query_acceleration = optional(bool)
   }))
   default  = {}
   nullable = false

   validation {
       condition = alltrue([for w in values(var.warehouse_overrides) : contains([
           "XSMALL", "X-SMALL", "SMALL", "MEDIUM", "LARGE", "XLARGE", "X-LARGE",
           "XXLARGE", "X2LARGE", "2X-LARGE", "XXXLARGE", "X3LARGE", "3X-LARGE",
           "X4LARGE", "4X-LARGE", "X5LARGE", "5X-LARGE", "X6LARGE", "6X-LARGE",
       ], upper(coalesce(w.warehouse_size, "XSMALL")))])
       error_message = "warehouse_size must be a Snowflake warehouse size, e.g. \"xsmall\", \"small\", \"medium\", \"large\"."
   }
   validation {
       condition     = alltrue([for w in values(var.warehouse_overrides) : contains(["STANDARD", "ECONOMY"], upper(coalesce(w.scaling_policy, "STANDARD")))])
       error_message = "scaling_policy must be \"STANDARD\" or \"ECONOMY\"."
   }
   validation {
       condition     = alltrue([for w in values(var.warehouse_overrides) : contains(["1", "2"], coalesce(w.generation, "1"))])
       error_message = "generation must be \"1\" or \"2\"."
   }
   validation {
       condition     = alltrue([for w in values(var.warehouse_overrides) : coalesce(w.auto_suspend, 0) >= 0])
       error_message = "auto_suspend must be 0 or more seconds."
   }
   validation {
       condition = alltrue([for w in values(var.warehouse_overrides) :
           coalesce(w.min_cluster_count, 1) >= 1 &&
           coalesce(w.min_cluster_count, 1) <= coalesce(w.max_cluster_count, 1)
       ])
       error_message = "min_cluster_count must be at least 1 and no more than max_cluster_count (set max_cluster_count when raising min_cluster_count)."
   }
}
