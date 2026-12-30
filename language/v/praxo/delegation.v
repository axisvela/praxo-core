module praxo

import time

pub struct SubagentRequest {
pub mut:
	parent_session_id string
	agent_id          string
	prompt            string
	mode              string
}

pub struct SubagentResult {
pub:
	task_id  string
	agent_id string
	output   string
}

pub struct SubagentTask {
pub mut:
	id                string
	parent_session_id string
	agent_id          string
	mode              string
	status            string
	output            string
	error             string
	created_at        string
	updated_at        string
}

pub type SubagentRunner = fn (request SubagentRequest) !SubagentResult

pub type SubagentClock = fn () i64

pub fn subagent_default_clock() i64 {
	return time.now().unix_nano()
}

pub fn subagent_request(parent_session_id string, agent_id string, prompt string) SubagentRequest {
	return SubagentRequest{
		parent_session_id: parent_session_id
		agent_id: agent_id
		prompt: prompt
		mode: 'isolated'
	}
}

pub fn subagent_request_mode(parent_session_id string, agent_id string, prompt string, mode string) SubagentRequest {
	return SubagentRequest{
		parent_session_id: parent_session_id
		agent_id: agent_id
		prompt: prompt
		mode: if mode != '' { mode } else { 'isolated' }
	}
}

pub fn subagent_result(task_id string, agent_id string, output string) SubagentResult {
	return SubagentResult{task_id: task_id, agent_id: agent_id, output: output}
}
