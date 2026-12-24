package portableconfig

import (
	"errors"
	"fmt"
)

func resolveMCP(config Config, binder Binder, report *AssemblyReport, lifetime *candidateLifetime) []Diagnostic {
	serverBinder, _ := binder.(MCPServerBinder)
	planner, _ := binder.(MCPServerPlanner)
	for index, server := range config.MCPServers {
		path := []string{"mcpServers", fmt.Sprint(index)}
		planned := lifetime != nil && !nilBinding(planner)
		if !planned && nilBinding(serverBinder) {
			if server.IsRequired() {
				return []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", path, "MCP server binding is not supplied by the host")}
			}
			report.SkippedMCPServers = append(report.SkippedMCPServers, server.ID)
			continue
		}
		var instance MCPServerBinding
		var plan MCPServerPlan
		var err error
		if planned {
			plan, err = planner.PlanMCPServer(server.ID, server.Binding)
			instance = plan.Binding
		} else {
			instance, err = serverBinder.MCPServer(server.ID, server.Binding)
		}
		if err != nil || instance.ID != server.ID || instance.Binding != server.Binding {
			absent := errors.Is(err, ErrMCPBindingAbsent) && instance.ID == "" && instance.Binding == "" &&
				len(instance.Capabilities) == 0 && nilBinding(instance.Value) && plan.Open == nil
			if !server.IsRequired() && (lifetime == nil || absent) {
				report.SkippedMCPServers = append(report.SkippedMCPServers, server.ID)
				continue
			}
			return []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", path, "MCP server binding is not supplied by the host")}
		}
		missingCapability := false
		for _, capability := range server.Capabilities {
			found := false
			for _, supplied := range instance.Capabilities {
				if supplied == capability {
					found = true
					break
				}
			}
			if !found {
				missingCapability = true
				break
			}
		}
		if missingCapability {
			if !server.IsRequired() && lifetime == nil {
				report.SkippedMCPServers = append(report.SkippedMCPServers, server.ID)
				continue
			}
			return []Diagnostic{diag("binding", "CONFIG_BINDING_UNRESOLVED", append(path, "capabilities"), "MCP server capability is not supplied by the host")}
		}
		if planned {
			plan.Binding.Capabilities = append([]string(nil), instance.Capabilities...)
			lifetime.plans = append(lifetime.plans, plan)
			lifetime.planPaths = append(lifetime.planPaths, path)
		}
		report.MCPServers = append(report.MCPServers, server.ID)
	}
	return nil
}
