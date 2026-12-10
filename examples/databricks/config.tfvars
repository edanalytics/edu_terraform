
workspace_id = "workspace_id"
storage_location = "metastore_storage_location"

# (optional) default environments are prod and dev; uncomment this if you also want test.
# environments = [
#     {
#         name = "prod"
#         prefix = ""
#         suffix = ""
#     },
#     {
#         name = "dev"
#         prefix = "dev_"
#         suffix = "_dev"
#     },
#     {
#         name = "test"
#         prefix = "test_"
#         suffix = "_test"
#     }
# ]

# Optional: customize SQL warehouses for this deployment. Omitted settings keep the template defaults.
# Keys: "loading_prod", "loading_dev", "transforming_prod", "transforming_dev", "district_ad_hoc"
# warehouse_overrides = {
#   transforming_prod = {
#     cluster_size     = "Medium"   # case-sensitive
#     max_num_clusters = 3
#     auto_stop_mins   = 5
#   }
# }
