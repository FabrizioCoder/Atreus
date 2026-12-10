// expect: field `config.Secret.value` is not public
// A Secret's value is reachable only through reveal(), never by reading the field.
module main

import config

fn main() {
	s := config.Secret.new('some-credential-value')
	println(s.value)
}
