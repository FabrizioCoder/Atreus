module config

import os

// get reads a setting from the environment: NAME, or the contents of the file named by
// NAME_FILE (Docker and Kubernetes secrets). NAME wins when both are set.
pub fn get(name string) ?string {
	if v := os.getenv_opt(name) {
		if v.trim_space() != '' {
			return v.trim_space()
		}
	}
	if path := os.getenv_opt('${name}_FILE') {
		if path.trim_space() != '' {
			text := os.read_file(path.trim_space()) or { return none }
			return text.trim_space()
		}
	}
	return none
}

// secret reads a required credential with `get`.
pub fn secret(name string) !Secret {
	v := get(name) or { return error('config: ${name} (or ${name}_FILE) is not set') }
	return Secret.new(v)
}

// optional_secret reads a credential that may be absent.
pub fn optional_secret(name string) ?Secret {
	v := get(name)?
	return Secret.new(v)
}

pub fn get_or(name string, default string) string {
	return get(name) or { default }
}

pub fn int_or(name string, default int) !int {
	v := get(name) or { return default }
	if !v.is_int() {
		return error('config: ${name} must be an integer, got `${v}`')
	}
	return v.int()
}

pub fn bool_or(name string, default bool) !bool {
	v := get(name) or { return default }
	return match v.to_lower() {
		'1', 'true', 'yes', 'on' { true }
		'0', 'false', 'no', 'off' { false }
		else { error('config: ${name} must be true or false, got `${v}`') }
	}
}

// load_dotenv sets the variables of a `.env` file that are not already set, for development.
// Production reads the real environment or secret files only.
pub fn load_dotenv(path string) {
	text := os.read_file(path) or { return }
	for raw in text.split_into_lines() {
		line := raw.trim_space()
		if line == '' || line.starts_with('#') || !line.contains('=') {
			continue
		}
		key := line.all_before('=').trim_space()
		mut value := line.all_after('=').trim_space()
		if value.len >= 2 && ((value[0] == `"` && value[value.len - 1] == `"`)
			|| (value[0] == `'` && value[value.len - 1] == `'`)) {
			value = value[1..value.len - 1]
		}
		if os.getenv(key) == '' {
			os.setenv(key, value, true)
		}
	}
}
