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
	rules := append(rulesOf(t, docs, "ClusterRole", outbox), rulesOf(t, docs, "Role", outbox)...)
	wantWrites := []string{
		"/configmaps create",
		"/configmaps update outbox-sync-history",
		"/secrets patch " + secret,
	}
	if got := writes(rules); !slices.Equal(got, wantWrites) {
		t.Errorf("outbox-syncer writes %v, want %v", got, wantWrites)
	}
	wantReads := readAll(
		"/configmaps",
		"/secrets",
		"helm.toolkit.fluxcd.io/helmreleases",
		"ui.k8s.appscode.com/features",
	)
	if got := reads(rules); !slices.Equal(got, wantReads) {
		t.Errorf("outbox-syncer reads %v, want %v", got, wantReads)
	}
}

// Test_AceClusterRole checks what b3 may read, and what it may write outside the release namespace.
func Test_AceClusterRole(t *testing.T) {
	const name = "cred-check-ace"
	// b3 reads through a cache: a kind it cannot list and watch makes the request hang.
	wantReads := append(readAll(
		"/configmaps",
		"/namespaces",
		"/nodes",
		"/secrets",
		"/serviceaccounts",
		"/services",
		"apps/statefulsets",
		"batch/jobs",
		"catalog.klusters.dev/*",
		"charts.x-helm.dev/clusterchartpresets",
		"helm.toolkit.fluxcd.io/helmreleases",
		"meta.k8s.appscode.com/clusterprofiles",
		"rbac.authorization.k8s.io/clusterrolebindings",
		"rbac.authorization.k8s.io/clusterroles",
		"rbac.authorization.k8s.io/rolebindings",
		"rbac.authorization.k8s.io/roles",
		"source.toolkit.fluxcd.io/helmrepositories",
		"storage.k8s.io/storageclasses",
		"trickstercache.org/*",
		"ui.k8s.appscode.com/features",
		"ui.k8s.appscode.com/featuresets",
	), "cluster.open-cluster-management.io/clusterclaims features.ace.info: get")
	slices.Sort(wantReads)

	for tc, c := range map[string]struct {
		values    map[string]any
		capi      bool
		roleReads []string
	}{
		"default":  {capi: true},
		"capi off": {values: map[string]any{"rbac": map[string]any{"capi": map[string]any{"enabled": false}}}},
		"hosted": {
			values:    map[string]any{"global": map[string]any{"platform": map[string]any{"host": "ace.example.com", "deploymentType": "Hosted"}}},
			capi:      true,
			roleReads: []string{"/pods: get"}, // selfhost render Jobs copy the server's pod
		},
	} {
		t.Run(tc, func(t *testing.T) {
			docs := renderAce(t, c.values)
			rules := rulesOf(t, docs, "ClusterRole", name)
			if got := reads(rules); !slices.Equal(got, wantReads) {
				t.Errorf("cluster-wide reads = %v, want %v", got, wantReads)
			}
			got := writes(rules)
			if !c.capi {
				if want := []string{"source.toolkit.fluxcd.io/helmrepositories create"}; !slices.Equal(got, want) {
					t.Errorf("cluster-wide writes = %v, want %v", got, want)
				}
			} else {
				for _, want := range []string{"/secrets *", "/namespaces *", "rbac.authorization.k8s.io/clusterrolebindings *", "batch/jobs *", "/services create"} {
					if !slices.Contains(got, want) {
						t.Errorf("cluster-wide writes %v miss %q, which vclusters need", got, want)
					}
				}
			}

			role := rulesOf(t, docs, "Role", name)
			for _, want := range []string{"/secrets create", "/secrets patch", "/configmaps create", "batch/jobs create", "trickstercache.org/* deletecollection"} {
				if !slices.Contains(writes(role), want) {
					t.Errorf("release namespace writes %v miss %q", writes(role), want)
				}
			}
			if got := reads(role); !slices.Equal(got, c.roleReads) {
				t.Errorf("release namespace reads = %v, want %v", got, c.roleReads)
			}

			want := []string{"ClusterRole/" + name, "Role/" + name}
			var refs []string
			for _, ref := range subjects(t, docs)[name] {
				switch {
				case strings.Contains(ref, "license"):
				case ref == "Role/"+name+"-upgrader-token":
					// The platform upgrader's: b3 may request tokens of that one ServiceAccount, and no more.
					token := rulesOf(t, docs, "Role", name+"-upgrader-token")
					wantToken := []string{"/serviceaccounts/token create " + name + "-upgrader"}
					if got := writes(token); !slices.Equal(got, wantToken) || len(reads(token)) > 0 {
						t.Errorf("Role %s-upgrader-token allows %v and reads %v, want only %v", name, got, reads(token), wantToken)
					}
				default:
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

// Test_AceSetupCAPICluster checks that the setup Job is not asked to create a cluster b3 has no rights to create.
func Test_AceSetupCAPICluster(t *testing.T) {
	setup := map[string]any{"config": map[string]any{"selfManagement": map[string]any{"createCAPICluster": true}}}
	renderAce(t, map[string]any{"setupJob": setup})

	_, err := templateAce(t, map[string]any{
		"setupJob": setup,
		"rbac":     map[string]any{"capi": map[string]any{"enabled": false}},
	})
	if err == nil || !strings.Contains(err.Error(), "createCAPICluster needs rbac.capi.enabled") {
		t.Errorf("helm template with createCAPICluster and rbac.capi.enabled=false: %v, want a refusal", err)
	}
}

// renderAce is templateAce of values the chart accepts.
func renderAce(t *testing.T, vals map[string]any) []map[string]any {
	t.Helper()
	docs, err := templateAce(t, vals)
	if err != nil {
		t.Fatal(err)
	}
	return docs
}

// templateAce renders the ace chart with the sub-charts it takes from this repository and every workload of theirs on,
// without the sub-charts it pulls from elsewhere.
func templateAce(t *testing.T, vals map[string]any) ([]map[string]any, error) {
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
	return renderChart(dir, values, t.TempDir())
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

// writes lists "group/resource verb [resourceName]" of everything rules allow besides reading.
func writes(rules []rbac.PolicyRule) []string {
	var out []string
	for _, r := range rules {
		for _, group := range r.APIGroups {
			for _, res := range r.Resources {
				for _, verb := range r.Verbs {
					if slices.Contains(readVerbs, verb) {
						continue
					}
					if len(r.ResourceNames) == 0 {
						out = append(out, group+"/"+res+" "+verb)
					}
					for _, name := range r.ResourceNames {
						out = append(out, group+"/"+res+" "+verb+" "+name)
					}
				}
			}
		}
	}
	slices.Sort(out)
	return slices.Compact(out)
}

var readVerbs = []string{"get", "list", "watch"}

// reads lists "group/resource [resourceName]: verbs" of what rules allow to read.
func reads(rules []rbac.PolicyRule) []string {
	verbs := map[string][]string{}
	for _, r := range rules {
		var granted []string
		for _, verb := range readVerbs {
			if slices.Contains(r.Verbs, verb) || slices.Contains(r.Verbs, rbac.VerbAll) {
				granted = append(granted, verb)
			}
		}
		if len(granted) == 0 {
			continue
		}
		for _, group := range r.APIGroups {
			for _, res := range r.Resources {
				names := r.ResourceNames
				if len(names) == 0 {
					names = []string{""}
				}
				for _, name := range names {
					key := strings.TrimSpace(group + "/" + res + " " + name)
					verbs[key] = append(verbs[key], granted...)
				}
			}
		}
	}
	out := make([]string, 0, len(verbs))
	for key, v := range verbs {
		slices.Sort(v)
		out = append(out, key+": "+strings.Join(slices.Compact(v), ","))
	}
	slices.Sort(out)
	return out
}

// readAll is reads of rules that let one get, list and watch each of resources.
func readAll(resources ...string) []string {
	out := make([]string, 0, len(resources))
	for _, r := range resources {
		out = append(out, r+": get,list,watch")
	}
	slices.Sort(out)
	return out
}
