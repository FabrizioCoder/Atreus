// Compiles every module of the layout (docs/architecture.md), including the ones that are still
// empty, so a broken module fails CI even before a binary imports it.
module main

import commands as _
import config as _
import edge as _
import i18n as _
import input as _
import jobs as _
import obs as _
import render as _
import riot as _
import staticdata as _
import stats as _
import store as _
import tracking as _

fn test_every_module_compiles() {
	assert true
}
