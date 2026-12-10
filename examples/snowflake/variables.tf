# SPDX-FileCopyrightText: 2022 Education Analytics
# SPDX-License-Identifier: MPL-2.0

variable snowflake_profile {
  type = string
}
# Per-deployment warehouse settings; see `warehouse_overrides` in modules/edu-snowflake/variables.tf
variable warehouse_overrides {
  type    = any
  default = {}
}
