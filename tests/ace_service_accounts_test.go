/*
Copyright AppsCode Inc. and Contributors

Licensed under the AppsCode Community License 1.0.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    https://github.com/appscode/licenses/raw/1.0.0/AppsCode-Community-1.0.0.md

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	apps "k8s.io/api/apps/v1"
	batch "k8s.io/api/batch/v1"
	core "k8s.io/api/core/v1"
	rbac "k8s.io/api/rbac/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"sigs.k8s.io/yaml"
)

// Test_AceServiceAccounts checks that only b3 (platform-api, its worker and the setup Job) runs as the ace
// ServiceAccount, that the consoles and Grafana get no token, and that outbox-syncer has its own account and rights.
func Test_AceServiceAccounts(t *testing.T) {
	docs := renderAce(t, nil)

	// The release of renderChart is cred-check, and the chart's nameOverride is ace.
	const b3 = "cred-check-ace"
	pods := podSpecs(t, docs)
	accounts := map[string]*core.ServiceAccount{}
	for _, sa := range objects[core.ServiceAccount](t, docs, "ServiceAccount") {
		accounts[sa.Name] = &sa
	}

	for _, name := range []string{"cred-check-platform-api", "cred-check-platform-api-worker", b3 + "-setup"} {
		pod, ok := pods[name]
		if !ok {
			t.Errorf("%s not rendered", name)
			continue
		}
		if pod.ServiceAccountName != b3 {
			t.Errorf("%s runs as %q, want %q", name, pod.ServiceAccountName, b3)
		}
	}

	bindings := subjects(t, docs)
	for _, name := range []string{
		"cred-check-platform-ui",
		"cred-check-cluster-ui",
		"cred-check-kubedb-ui",
		"cred-check-grafana",
		"cred-check-patch-console-ui",
		"cred-check-trust-console-ui",
	} {
		pod, ok := pods[name]
		if !ok {
			t.Errorf("%s not rendered", name)
			continue
		}
		if pod.ServiceAccountName != name {
			t.Errorf("%s runs as %q, want its own ServiceAccount", name, pod.ServiceAccountName)
		}
		if pod.AutomountServiceAccountToken == nil || *pod.AutomountServiceAccountToken {
			t.Errorf("%s: automountServiceAccountToken = %v, want false", name, pod.AutomountServiceAccountToken)
		}
		if sa := accounts[name]; sa == nil || sa.AutomountServiceAccountToken == nil || *sa.AutomountServiceAccountToken {
			t.Errorf("ServiceAccount %s is missing or automounts its token", name)
		}
		if refs := bindings[name]; len(refs) > 0 {
			t.Errorf("ServiceAccount %s is bound to %v, want no rights", name, refs)
		}
	}

	const outbox = "cred-check-outbox-syncer"
	if pod, ok := pods[outbox]; !ok || pod.ServiceAccountName != outbox {
		t.Errorf("outbox-syncer runs as %q, want %q", pod.ServiceAccountName, outbox)
	}
	if accounts[outbox] == nil {
		t.Errorf("ServiceAccount %s not rendered", outbox)
	}
	want := []string{"ClusterRole/" + outbox, "Role/" + outbox}
	if got := slices.Sorted(slices.Values(bindings[outbox])); !slices.Equal(got, want) {
		t.Errorf("ServiceAccount %s is bound to %v, want %v", outbox, got, want)
	}

	// Its one Secret write names the Secret it is told to write.
	var secret string
	for _, c := range pods[outbox].Containers {
		for _, env := range c.Env {
			if env.Name == "B3_SYSTEM_CONFIG_SECRET_NAME" {
				secret = env.Value
			}
		}
	}
	if secret != b3+"-system-config" {
		t.Errorf("outbox-syncer B3_SYSTEM_CONFIG_SECRET_NAME = %q, want %s-system-config", secret, b3)
	}
	wantWrites := []string{
		"configmaps create",
		"configmaps update outbox-sync-history",
		"secrets patch " + secret,
	}
	if got := writes(append(rulesOf(t, docs, "ClusterRole", outbox), rulesOf(t, docs, "Role", outbox)...)); !slices.Equal(got, wantWrites) {
		t.Errorf("outbox-syncer writes %v, want %v", got, wantWrites)
	}
}

// Test_AceClusterRole checks what b3 may write outside the release namespace.
func Test_AceClusterRole(t *testing.T) {
	const name = "cred-check-ace"
	for tc, c := range map[string]struct {
		values map[string]any
		capi   bool
	}{
		"default":  {capi: true},
		"capi off": {values: map[string]any{"rbac": map[string]any{"capi": map[string]any{"enabled": false}}}},
	} {
		t.Run(tc, func(t *testing.T) {
			docs := renderAce(t, c.values)
			got := writes(rulesOf(t, docs, "ClusterRole", name))
			if !c.capi {
				if want := []string{"helmrepositories create"}; !slices.Equal(got, want) {
					t.Errorf("cluster-wide writes = %v, want %v", got, want)
				}
			} else {
				for _, want := range []string{"secrets *", "namespaces *", "clusterrolebindings *", "jobs *", "services create"} {
					if !slices.Contains(got, want) {
						t.Errorf("cluster-wide writes %v miss %q, which vclusters need", got, want)
					}
				}
			}

			role := writes(rulesOf(t, docs, "Role", name))
			for _, want := range []string{"secrets create", "secrets patch", "configmaps create", "jobs create", "* deletecollection"} {
				if !slices.Contains(role, want) {
					t.Errorf("release namespace writes %v miss %q", role, want)
				}
			}

			want := []string{"ClusterRole/" + name, "Role/" + name}
			var refs []string
			for _, ref := range subjects(t, docs)[name] {
				if !strings.Contains(ref, "license") {
					refs = append(refs, ref)
				}
			}
			slices.Sort(refs)
			if !slices.Equal(refs, want) {
				t.Errorf("ServiceAccount %s is bound to %v, want %v and the license roles", name, refs, want)
			}
		})
	}
}

// renderAce renders the ace chart with the sub-charts it takes from this repository and every workload of theirs on,
// without the sub-charts it pulls from elsewhere.
func renderAce(t *testing.T, vals map[string]any) []map[string]any {
	t.Helper()
	root, err := rootDir()
	if err != nil {
		t.Fatal(err)
	}
	charts := filepath.Join(root, "charts")
	dir := filepath.Join(t.TempDir(), "ace")
	for _, f := range []string{"values.yaml", "templates"} {
		copyTree(t, filepath.Join(charts, "ace", f), filepath.Join(dir, f))
	}

	data, err := os.ReadFile(filepath.Join(charts, "ace", "Chart.yaml"))
	if err != nil {
		t.Fatal(err)
	}
	var chart map[string]any
	if err := yaml.Unmarshal(data, &chart); err != nil {
		t.Fatal(err)
	}
	var local []any
	for _, dep := range chart["dependencies"].([]any) {
		d := dep.(map[string]any)
		if path, ok := strings.CutPrefix(d["repository"].(string), "file://"); ok {
			copyTree(t, filepath.Join(charts, "ace", path), filepath.Join(dir, "charts", d["name"].(string)))
			local = append(local, d)
		}
	}
	chart["dependencies"] = local
	if data, err = yaml.Marshal(chart); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "Chart.yaml"), data, 0o600); err != nil {
		t.Fatal(err)
	}

	values := map[string]any{
		"cadence": map[string]any{"enabled": false},
		"gateway": map[string]any{"enabled": true}, // the consoles are routed on it
		"global":  map[string]any{"platform": map[string]any{"host": "ace.example.com"}},
		"settings": map[string]any{
			"db":           map[string]any{"auth": map[string]any{"password": "pw"}},
			"patchConsole": map[string]any{"org": "o"},
			"trustConsole": map[string]any{"org": "o"},
		},
	}
	for _, c := range []string{"platform-api", "platform-ui", "cluster-ui", "kubedb-ui", "grafana", "outbox-syncer", "patch-console-ui", "trust-console-ui"} {
		values[c] = map[string]any{"enabled": true}
	}
	for k, v := range vals {
		values[k] = v
	}
	docs, err := renderChart(dir, values, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return docs
}

func copyTree(t *testing.T, src, dst string) {
	t.Helper()
	info, err := os.Stat(src)
	if err != nil {
		t.Fatal(err)
	}
	if info.IsDir() {
		err = os.CopyFS(dst, os.DirFS(src))
	} else {
		var data []byte
		if data, err = os.ReadFile(src); err == nil {
			if err = os.MkdirAll(filepath.Dir(dst), 0o755); err == nil {
				err = os.WriteFile(dst, data, 0o600)
			}
		}
	}
	if err != nil {
		t.Fatal(err)
	}
}

// objects returns the rendered objects of kind.
func objects[T any](t *testing.T, docs []map[string]any, kind string) []T {
	t.Helper()
	var out []T
	for _, doc := range docs {
		if doc["kind"] != kind {
			continue
		}
		var obj T
		if err := runtime.DefaultUnstructuredConverter.FromUnstructured(doc, &obj); err != nil {
			t.Fatal(err)
		}
		out = append(out, obj)
	}
	return out
}

// podSpecs returns the pod specs of the rendered Deployments, StatefulSets and Jobs by name.
func podSpecs(t *testing.T, docs []map[string]any) map[string]core.PodSpec {
	t.Helper()
	out := map[string]core.PodSpec{}
	for _, o := range objects[apps.Deployment](t, docs, "Deployment") {
		out[o.Name] = o.Spec.Template.Spec
	}
	for _, o := range objects[apps.StatefulSet](t, docs, "StatefulSet") {
		out[o.Name] = o.Spec.Template.Spec
	}
	for _, o := range objects[batch.Job](t, docs, "Job") {
		out[o.Name] = o.Spec.Template.Spec
	}
	return out
}

// subjects returns the roles bound to each ServiceAccount.
func subjects(t *testing.T, docs []map[string]any) map[string][]string {
	t.Helper()
	out := map[string][]string{}
	add := func(ref rbac.RoleRef, subs []rbac.Subject) {
		for _, s := range subs {
			out[s.Name] = append(out[s.Name], ref.Kind+"/"+ref.Name)
		}
	}
	for _, b := range objects[rbac.ClusterRoleBinding](t, docs, "ClusterRoleBinding") {
		add(b.RoleRef, b.Subjects)
	}
	for _, b := range objects[rbac.RoleBinding](t, docs, "RoleBinding") {
		add(b.RoleRef, b.Subjects)
	}
	return out
}

func rulesOf(t *testing.T, docs []map[string]any, kind, name string) []rbac.PolicyRule {
	t.Helper()
	for _, r := range objects[rbac.ClusterRole](t, docs, kind) { // a Role has the same fields
		if r.Name == name {
			return r.Rules
		}
	}
	t.Fatalf("%s %s not rendered", kind, name)
	return nil
}

// writes lists "resource verb [resourceName]" of everything rules allow besides reading.
func writes(rules []rbac.PolicyRule) []string {
	var out []string
	for _, r := range rules {
		for _, res := range r.Resources {
			for _, verb := range r.Verbs {
				if slices.Contains([]string{"get", "list", "watch"}, verb) {
					continue
				}
				if len(r.ResourceNames) == 0 {
					out = append(out, res+" "+verb)
				}
				for _, name := range r.ResourceNames {
					out = append(out, res+" "+verb+" "+name)
				}
			}
		}
	}
	slices.Sort(out)
	return slices.Compact(out)
}
