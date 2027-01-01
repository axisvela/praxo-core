module main

import praxo.spec05suite

@[export: 'praxo_v_spec05_run']
pub fn praxo_v_spec05_run() int {
	spec05suite.run_all05()
	return 0
}
