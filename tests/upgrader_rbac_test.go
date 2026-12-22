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
	"reflect"
	"strings"
	"testing"
)

// upgraderChart is the ace chart's helpers, values and upgrader templates, with platform-api as its
// only sub-chart (helm would have to download the others).
func upgraderChart(t *testing.T) string {
	t.Helper()
	root, err := rootDir()
	if err != nil {
		t.Fatal(err)
	}
	ace := filepath.Join(root, "charts", "ace")
	dir := filepath.Join(t.TempDir(), "ace")
	if err := os.MkdirAll(filepath.Join(dir, "templates", "upgrader"), 0o755); err != nil {
		t.Fatal(err)
	}
	copyFile := func(from, to string) {
		data, err := os.ReadFile(from)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(to, data, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(dir, "Chart.yaml"), []byte("apiVersion: v2\nname: ace\nversion: v0.0.0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	copyFile(filepath.Join(ace, "values.yaml"), filepath.Join(dir, "values.yaml"))
	helpers, err := filepath.Glob(filepath.Join(ace, "templates", "_*.tpl"))
	if err != nil || len(helpers) == 0 {
		t.Fatalf("no ace chart helpers: %v", err)
	}
	for _, h := range helpers {
		copyFile(h, filepath.Join(dir, "templates", filepath.Base(h)))
	}
	for _, f := range []string{"serviceaccount.yaml", "rbac.yaml"} {
		copyFile(filepath.Join(ace, "templates", "upgrader", f), filepath.Join(dir, "templates", "upgrader", f))
	}
	platformAPI := os.DirFS(filepath.Join(root, "charts", "platform-api"))
	if err := os.CopyFS(filepath.Join(dir, "charts", "platform-api"), platformAPI); err != nil {
		t.Fatal(err)
	}
	return dir
}

func findDoc(docs []map[string]any, kind, name string) map[string]any {
	for _, d := range docs {
		if d["kind"] == kind && d["metadata"].(map[string]any)["name"] == name {
			return d
		}
	}
	return nil
}

// The upgrade job runs as its own ServiceAccount, and platform-api may request tokens of that
// ServiceAccount only.
func TestUpgraderServiceAccountAndTokenRole(t *testing.T) {
	chart := upgraderChart(t)

	// Release ace, as installed: b3 looks the ServiceAccounts up by these names.
	docs, err := renderRelease("ace", chart, map[string]any{}, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if findDoc(docs, "ServiceAccount", "ace-upgrader") == nil {
		t.Error("ServiceAccount ace-upgrader not rendered")
	}

	crb := findDoc(docs, "ClusterRoleBinding", "ace-upgrader")
	if crb == nil {
		t.Fatal("ClusterRoleBinding ace-upgrader not rendered")
	}
	if got := crb["roleRef"].(map[string]any)["name"]; got != "cluster-admin" {
		t.Errorf("ClusterRoleBinding ace-upgrader roleRef = %v, want cluster-admin", got)
	}
	wantSubject := []any{map[string]any{"kind": "ServiceAccount", "name": "ace-upgrader", "namespace": "ace"}}
	if got := crb["subjects"]; !reflect.DeepEqual(got, wantSubject) {
		t.Errorf("ClusterRoleBinding ace-upgrader subjects = %v, want %v", got, wantSubject)
	}

	role := findDoc(docs, "Role", "ace-upgrader-token")
	if role == nil {
		t.Fatal("Role ace-upgrader-token not rendered")
	}
	wantRules := []any{map[string]any{
		"apiGroups":     []any{""},
		"resources":     []any{"serviceaccounts/token"},
		"resourceNames": []any{"ace-upgrader"},
		"verbs":         []any{"create"},
	}}
	if got := role["rules"]; !reflect.DeepEqual(got, wantRules) {
		t.Errorf("Role ace-upgrader-token rules = %v, want only create on serviceaccounts/token of ace-upgrader", got)
	}

	rb := findDoc(docs, "RoleBinding", "ace-upgrader-token")
	if rb == nil {
		t.Fatal("RoleBinding ace-upgrader-token not rendered")
	}
	// Its subject must be the ServiceAccount platform-api really runs as, API server and worker.
	for _, w := range []struct{ kind, name string }{
		{"StatefulSet", "ace-platform-api"},
		{"Deployment", "ace-platform-api-worker"},
	} {
		workload := findDoc(docs, w.kind, w.name)
		if workload == nil {
			t.Fatalf("%s %s not rendered", w.kind, w.name)
		}
		podSpec := workload["spec"].(map[string]any)["template"].(map[string]any)["spec"].(map[string]any)
		want := []any{map[string]any{"kind": "ServiceAccount", "name": podSpec["serviceAccountName"], "namespace": "ace"}}
		if got := rb["subjects"]; !reflect.DeepEqual(got, want) {
			t.Errorf("RoleBinding ace-upgrader-token subjects = %v, want the ServiceAccount of %s %s: %v", got, w.kind, w.name, want)
		}
	}

	// Same gate as ace-importer: an install without the importer gets no upgrader either.
	docs, err = renderRelease("ace", chart, map[string]any{"disableFeatures": []string{"consoleImporter"}}, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for _, d := range docs {
		if name, _ := d["metadata"].(map[string]any)["name"].(string); strings.HasPrefix(name, "ace-upgrader") {
			t.Errorf("consoleImporter off, but %s %s rendered", d["kind"], name)
		}
	}
}
