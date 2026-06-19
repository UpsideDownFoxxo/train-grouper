local function deep_compare(a, b, exclude)
	exclude = exclude or {}

	if type(a) ~= type(b) then
		return false
	end

	if type(a) == "table" then
		local visited_keys = {}

		for key, value in pairs(a) do
			if not exclude[key] then
				visited_keys[key] = true
				if not deep_compare(value, b[key]) then
					return false
				end
			end
		end

		for key, _ in pairs(b) do
			if not visited_keys[key] and not exclude[key] then
				return false
			end
		end

		return true
	end

	return a == b
end

---@param a any[]
---@param b any[]
---@param comparator function
local function compare_unordered(a, b, comparator)
	if #a ~= #b then
		return false
	end

	for _, a_value in pairs(a) do
		local success = false
		for _, b_value in pairs(b) do
			if comparator(a_value, b_value) then
				success = true
				break
			end
		end

		if not success then
			return false
		end
	end

	return true
end

---@param conditions WaitCondition[]
---@return WaitCondition[][]
local function extract_and_groups(conditions)
	local groups = {}
	local current_group = {}

	for _, condition in pairs(conditions) do
		if condition.compare_type == "or" then
			condition.compare_type = "and"

			if #current_group > 0 then
				table.insert(groups, current_group)
				current_group = {}
			end
		end

		table.insert(current_group, condition)
	end

	if #current_group > 0 then
		table.insert(groups, current_group)
	end

	return groups
end

---@param a_condition WaitCondition
---@param b_condition WaitCondition
---@return boolean
local function compare_condition(a_condition, b_condition)
	if not deep_compare(a_condition, b_condition, { condition = true }) then
		return false
	end

	local circuit_condition_types = {
		["item_count"] = true,
		["circuit"] = true,
		["fluid_count"] = true,
		["fuel_item_count_all"] = true,
		["fuel_item_count_any"] = true,
	}

	if not circuit_condition_types[a_condition.type] then
		return deep_compare(a_condition.condition, b_condition.condition)
	end

	local a_circuit = a_condition.condition
	local b_circuit = b_condition.condition

	if not a_circuit or not b_circuit then
		return a_circuit == b_circuit
	end

	---@cast a_circuit CircuitCondition
	---@cast b_circuit CircuitCondition

	if not a_circuit.second_signal or not b_circuit.second_signal then
		return deep_compare(a_condition.condition, b_condition.condition)
	end

	local operatorFlipTable = {
		["="] = "=",
		["≠"] = "≠",
		["<"] = ">",
		[">"] = "<",
		["≥"] = "≤",
		["≤"] = "≥",
	}

	local result = false

	if a_circuit.comparator == b_circuit.comparator then
		result = result
			or (
				deep_compare(a_circuit.first_signal, b_circuit.first_signal)
				and deep_compare(a_circuit.second_signal, b_circuit.second_signal)
			)
	end

	if a_circuit.comparator == operatorFlipTable[b_circuit.comparator] then
		result = result
			or (
				deep_compare(a_circuit.first_signal, b_circuit.second_signal)
				and deep_compare(a_circuit.second_signal, b_circuit.first_signal)
			)
	end

	return result
end

---@return boolean
---@param a ScheduleRecord
---@param b ScheduleRecord
local function compare_record(a, b)
	if a.station ~= b.station then
		return false
	end

	if a.created_by_interrupt ~= b.created_by_interrupt then
		return false
	end

	if a.temporary ~= b.temporary then
		return false
	end

	local a_conditions = a.wait_conditions
	local b_conditions = b.wait_conditions

	if a_conditions or b_conditions then
		if not a_conditions or not b_conditions then
			return false
		end

		if #a_conditions ~= #b_conditions then
			return false
		end

		return compare_unordered(
			extract_and_groups(a_conditions),
			extract_and_groups(b_conditions),
			function(a_and_grp, b_and_grp)
				return compare_unordered(a_and_grp, b_and_grp, compare_condition)
			end
		)
	end

	return true
end

---@param records ScheduleRecord[]
local function clean_interrupt_records(records)
	for i = #records, 1, -1 do
		if records[i].created_by_interrupt or records[i].temporary then
			table.remove(records, i)
		end
	end
end

---@param a LuaSchedule
---@param b LuaSchedule
local function compare_schedule(a, b, ignore_interrupts)
	if not ignore_interrupts then
		if a.interrupt_count ~= b.interrupt_count then
			return false
		end

		for i, a_interrupt in pairs(a.get_interrupts()) do
			local b_interrupt = b.get_interrupt(i)

			if not deep_compare(a_interrupt, b_interrupt) then
				return false
			end
		end
	end

	local a_records = a.get_records()
	local b_records = b.get_records()

	if not a_records or not b_records then
		return a_records == b_records
	end

	clean_interrupt_records(a_records)
	clean_interrupt_records(b_records)

	if #a_records ~= #b_records then
		return false
	end

	if #a_records == 0 then
		return true
	end

	local schedule_length = #a_records

	for offset = 1, schedule_length do
		local perm_success = true
		for i, a_record in pairs(a_records) do
			local b_record = b_records[(i + offset - 2) % schedule_length + 1]
			---@diagnostic disable-next-line: param-type-mismatch
			if not compare_record(a_record, b_record) then
				perm_success = false
				break
			end
		end

		if perm_success then
			return true
		end
	end

	return false
end

---@param table any
---@param predicate function
---@return {key:any,value:any}
local function find_in_table(table, predicate)
	for key, value in pairs(table) do
		if predicate(key, value) then
			return { key = key, value = value }
		end
	end

	return {}
end

---@param train LuaTrain
local function get_locomotive_indices(train)
	local front_mover_indices = {}

	for _, locomotive in pairs(train.locomotives.front_movers) do
		front_mover_indices[find_in_table(train.carriages, function(_, value)
			return value.unit_number == locomotive.unit_number
		end).key] =
			true
	end

	local back_mover_indices = {}

	for _, locomotive in pairs(train.locomotives.back_movers) do
		back_mover_indices[find_in_table(train.carriages, function(_, value)
			return value.unit_number == locomotive.unit_number
		end).key] =
			true
	end

	return { front_movers = front_mover_indices, back_movers = back_mover_indices }
end

---@param a LuaTrain
---@param b LuaTrain
---@return {matches:boolean,reversed:boolean?}
local function compare_train_shape_reversed(a, b)
	if #a.carriages ~= #b.carriages then
		return { matches = false }
	end

	for i, a_carriage in pairs(a.carriages) do
		local b_carriage = b.carriages[#a.carriages - i + 1]

		if a_carriage.type ~= b_carriage.type then
			return { matches = false }
		end
	end

	-- check if locomotives are oriented similarly
	local b_indices = get_locomotive_indices(b)
	local new_b_indices = { front_movers = {}, back_movers = {} }

	for k, _ in pairs(b_indices.front_movers) do
		new_b_indices.back_movers[#a.carriages - k + 1] = true
	end

	for k, _ in pairs(b_indices.back_movers) do
		new_b_indices.front_movers[#a.carriages - k + 1] = true
	end

	return { matches = deep_compare(get_locomotive_indices(a), new_b_indices), reversed = true }
end

---@param a LuaTrain
---@param b LuaTrain
---@return {matches:boolean,reversed:boolean?}
local function compare_train_shape(a, b)
	if #a.carriages ~= #b.carriages then
		goto not_match
	end

	for i, a_carriage in pairs(a.carriages) do
		local b_carriage = b.carriages[i]

		if a_carriage.type ~= b_carriage.type then
			goto not_match
		end
	end

	-- check if locomotives are oriented similarly
	if deep_compare(get_locomotive_indices(a), get_locomotive_indices(b)) then
		return { matches = true, reversed = false }
	end

	::not_match::
	return compare_train_shape_reversed(a, b)
end

script.on_event(prototypes.custom_input["group-trains-action"], function(e)
	local player = game.players[e.player_index]
	local reference_train = (player.selected or {}).train

	local function error(reason)
		player.create_local_flying_text({ create_at_cursor = true, text = reason })
		player.play_sound({ path = "utility/cannot_build" })
	end

	if not reference_train then
		error({ "player-message.no-valid-train" })
		return
	end

	if reference_train.carriages[1].force ~= player.force then
		error({ "player-message.train-invalid-force" })
		return
	end

	if reference_train.group == "" then
		error({ "player-message.train-missing-group" })
		return
	end

	local player_settings = settings.get_player_settings(player)

	local trains_grouped = 0
	for _, current_train in pairs(game.train_manager.get_trains({ force = player.force, group = "" })) do
		if current_train.id == reference_train.id then
			goto continue
		end

		local train_direction = compare_train_shape(current_train, reference_train)

		if
			(not player_settings["train-grouper_consider_train_shape"].value or train_direction.matches)
			and compare_schedule(
				current_train.get_schedule(),
				reference_train.get_schedule(),
				not player_settings["train-grouper_consider_train_interrupts"].value
			)
		then
			current_train.group = reference_train.group
			trains_grouped = trains_grouped + 1

			local function set_color(ref_carriage, current_carriage)
				if not ref_carriage.copy_color_from_train_stop then
					current_carriage.color = ref_carriage.color
				end

				current_carriage.copy_color_from_train_stop = ref_carriage.copy_color_from_train_stop
			end

			if player_settings["train-grouper_copy_color"].value and train_direction.matches then
				if train_direction.reversed then
					for i, ref_carriage in pairs(reference_train.carriages) do
						set_color(ref_carriage, current_train.carriages[#current_train.carriages - i + 1])
					end
				else
					for i, ref_carriage in pairs(reference_train.carriages) do
						set_color(ref_carriage, current_train.carriages[i])
					end
				end
			end
		end

		::continue::
	end

	if trains_grouped > 0 then
		player.create_local_flying_text({
			create_at_cursor = true,
			text = { "player-message.modified-trains", trains_grouped },
		})
		player.play_sound({ path = "utility/paste_activated" })
	else
		player.create_local_flying_text({
			create_at_cursor = true,
			text = { "player-message.modified-trains-no-train" },
		})
		player.play_sound({ path = "utility/cannot_build" })
	end
end)
