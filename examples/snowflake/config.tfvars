snowflake_profile = "profile_identifier" # (from Credential Setup documentation)

# Optional: customize warehouses for this deployment. Omitted settings keep the template defaults.
# Keys: "loading_prod", "loading_dev", "transforming_prod", "transforming_dev", "district_ad_hoc"
# warehouse_overrides = {
#   transforming_prod = {
#     warehouse_size    = "large"
#     max_cluster_count = 3        # multi-cluster requires Enterprise edition
#     scaling_policy    = "ECONOMY"
#     generation        = "2"
#   }
# }
