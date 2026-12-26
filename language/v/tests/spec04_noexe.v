module main

import praxo.spec04suite

@[export: 'praxo_v_spec04_run']
pub fn praxo_v_spec04_run() int {
	spec04suite.run_all04()
	return 0
}
