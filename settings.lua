

local commons = require("scripts.commons")

local prefix = commons.prefix

data:extend(
    {
		{
			type = "int-setting",
			name = prefix .. "-solver_iteration",
			setting_type = "runtime-global",
			default_value = 10,
			minimum_value = 3,
			maximum_value = 30,
			order = "aa"
		},
		{
			type = "bool-setting",
			name = prefix .. "-full_view",
			setting_type = "runtime-per-user",
			default_value = true,
			order = "ab"
		},
		{
			type = "bool-setting",
			name = prefix .. "-show_product_name",
			setting_type = "runtime-per-user",
			default_value = true,
			order = "ac"
		}
})
