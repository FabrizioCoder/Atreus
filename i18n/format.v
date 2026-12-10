module i18n

import math

struct NumberFormat {
	group           string
	decimal         string
	min_group_digit int // the fewest digits that get a separator (CLDR minimumGroupingDigits)
}

fn number_format(l Locale) NumberFormat {
	return match l.tag {
		// Spain: 1234 · 12.345 · 1.234,5 (no separator in four-digit numbers)
		'es-ES' { NumberFormat{'.', ',', 5} }
		else { NumberFormat{',', '.', 4} }
	}
}

// int formats an integer with the locale's grouping: 12,345 or 12.345.
pub fn (tr Translator) int(n i64) string {
	f := number_format(tr.locale)
	neg := n < 0
	digits := if neg { (-n).str() } else { n.str() }
	grouped := group_digits(digits, f)
	return if neg { '-${grouped}' } else { grouped }
}

// decimal formats `x` with exactly `places` decimals: 1,234.5 or 1.234,5.
pub fn (tr Translator) decimal(x f64, places int) string {
	f := number_format(tr.locale)
	if math.is_nan(x) || math.is_inf(x, 0) {
		return '-'
	}
	neg := x < 0
	rounded := round_to(math.abs(x), places)
	whole := i64(math.floor(rounded))
	mut out := group_digits(whole.str(), f)
	if places > 0 {
		frac := i64(math.round((rounded - f64(whole)) * math.pow(10, places)))
		fs := frac.str()
		out += f.decimal + '0'.repeat(places - fs.len) + fs
	}
	return if neg && rounded != 0 { '-${out}' } else { out }
}

// percent formats a ratio (0.5234) as a percentage with `places` decimals: 52.3% or 52,3 %.
pub fn (tr Translator) percent(ratio f64, places int) string {
	n := tr.decimal(ratio * 100, places)
	return if tr.locale.lang == .es { '${n} %' } else { '${n}%' }
}

fn round_to(x f64, places int) f64 {
	p := math.pow(10, places)
	return math.round(x * p) / p
}

fn group_digits(digits string, f NumberFormat) string {
	if digits.len < f.min_group_digit {
		return digits
	}
	mut parts := []string{}
	mut end := digits.len
	for end > 3 {
		parts.prepend(digits[end - 3..end])
		end -= 3
	}
	parts.prepend(digits[..end])
	return parts.join(f.group)
}
