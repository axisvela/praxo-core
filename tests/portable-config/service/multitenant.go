package service

import (
	"net/http"
)

const tenantHeader = "X-Praxo-Tenant"

// TenantRouter routes requests to separately assembled Services. This is
// routing isolation, not a process, memory, or privilege sandbox: the host must
// still isolate untrusted tenants at a stronger boundary if required.
type TenantRouter struct {
	tenants map[string]*Service
}

// NewTenantRouter copies the tenant map so later caller mutation cannot widen
// routing.
func NewTenantRouter(tenants map[string]*Service) *TenantRouter {
	copied := make(map[string]*Service, len(tenants))
	for tenant, instance := range tenants {
		if instance != nil {
			copied[tenant] = instance
		}
	}
	return &TenantRouter{tenants: copied}
}

// Handler requires a tenant header and never falls back to another tenant.
func (t *TenantRouter) Handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		tenant := r.Header.Get(tenantHeader)
		if tenant == "" {
			writeJSON(w, http.StatusBadRequest, errorResponse{Error: "tenant is required"})
			return
		}
		instance, ok := t.tenants[tenant]
		if !ok {
			writeJSON(w, http.StatusNotFound, errorResponse{Error: "unknown tenant"})
			return
		}
		instance.Handler().ServeHTTP(w, r)
	})
}
