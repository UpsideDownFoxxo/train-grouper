local copy_color = {
	type = "bool-setting",
	name = "train-grouper_copy_color",
	setting_type = "runtime-per-user",
	default_value = true,
}

local consider_shape = {
	type = "bool-setting",
	name = "train-grouper_consider_train_shape",
	setting_type = "runtime-per-user",
	default_value = true,
}

local consider_interrupts = {
	type = "bool-setting",
	name = "train-grouper_consider_train_interrupts",
	setting_type = "runtime-per-user",
	default_value = true,
}

data:extend({ copy_color, consider_shape, consider_interrupts })
