module config

import os
import time

fn test_secret_never_prints() {
	s := Secret.new('super-secret-value-123')
	assert '${s}' == '[redacted]'
	assert s.str() == '[redacted]'
	assert s.reveal() == 'super-secret-value-123'
}

fn test_redact_registered_values_and_patterns() {
	_ := Secret.new('my-database-password')
	assert redact('dial postgres://u:my-database-password@h') == 'dial postgres://u:[redacted]@h'
	key := 'RGAPI-' + '0123abcd-0123-4567-89ab-0123456789ab'
	assert redact('key=${key} end') == 'key=[redacted] end'
	token := 'MTIzNDU2Nzg5MDEyMzQ1Njc4.' + 'GabcDE.' + 'abcdefghijklmnopqrstuvwxyz0123456' // gitleaks:allow (fake)
	assert redact('Bot ${token}') == 'Bot [redacted]'
	// Ordinary text with dots is left alone.
	assert redact('version 1.2.3 of a.b.c') == 'version 1.2.3 of a.b.c'
	// Short values are not registered, so they do not mangle text.
	_ := Secret.new('abc')
	assert redact('abc') == 'abc'
}

fn test_get_reads_env_then_file() {
	os.unsetenv('ATREUS_TEST_X')
	path := os.join_path(os.temp_dir(), 'atreus_test_x_${os.getpid()}')
	os.write_file(path, 'from-file\n')!
	os.setenv('ATREUS_TEST_X_FILE', path, true)
	assert get('ATREUS_TEST_X')? == 'from-file'
	os.setenv('ATREUS_TEST_X', 'from-env', true)
	assert get('ATREUS_TEST_X')? == 'from-env'
	os.unsetenv('ATREUS_TEST_X')
	os.unsetenv('ATREUS_TEST_X_FILE')
	assert get('ATREUS_TEST_X') == none
	if _ := secret('ATREUS_TEST_X') {
		assert false
	}
	os.rm(path)!
}

fn test_typed_getters() {
	os.setenv('ATREUS_TEST_N', '42', true)
	assert int_or('ATREUS_TEST_N', 1)! == 42
	os.setenv('ATREUS_TEST_N', 'x', true)
	if _ := int_or('ATREUS_TEST_N', 1) {
		assert false
	}
	os.setenv('ATREUS_TEST_N', 'yes', true)
	assert bool_or('ATREUS_TEST_N', false)!
	os.unsetenv('ATREUS_TEST_N')
	assert int_or('ATREUS_TEST_N', 7)! == 7
}

fn test_rotating_secret_picks_up_a_new_file() {
	os.unsetenv('ATREUS_TEST_KEY')
	path := os.join_path(os.temp_dir(), 'atreus_test_key_${os.getpid()}')
	os.write_file(path, 'first-key-value')!
	os.setenv('ATREUS_TEST_KEY_FILE', path, true)
	mut r := rotating_secret('ATREUS_TEST_KEY')!
	assert r.get().reveal() == 'first-key-value'
	assert !r.refresh()!
	time.sleep(1100 * time.millisecond) // mtime has one-second resolution
	os.write_file(path, 'second-key-value')!
	assert r.refresh()!
	assert r.get().reveal() == 'second-key-value'
	assert redact('second-key-value') == '[redacted]'
	os.unsetenv('ATREUS_TEST_KEY_FILE')
	os.rm(path)!
}

fn test_load_dotenv_does_not_override() {
	path := os.join_path(os.temp_dir(), 'atreus_dotenv_${os.getpid()}')
	os.write_file(path, '# c\nATREUS_TEST_A=1\nATREUS_TEST_B="two words"\n')!
	os.setenv('ATREUS_TEST_A', 'kept', true)
	load_dotenv(path)
	assert os.getenv('ATREUS_TEST_A') == 'kept'
	assert os.getenv('ATREUS_TEST_B') == 'two words'
	os.unsetenv('ATREUS_TEST_A')
	os.unsetenv('ATREUS_TEST_B')
	os.rm(path)!
}
