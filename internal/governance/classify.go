package governance

import (
	"github.com/axisvela/praxo-core/v2/pkg/agent"
)

type ErrorClass = agent.ErrorClass

func ClassifyError(err error, operation string) ErrorClass {
	return agent.ClassifyError(err, operation)
}
