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
	"path/filepath"
	"slices"
	"strings"
	"testing"

	apps "k8s.io/api/apps/v1"
	core "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/runtime"
)

const saTokenPath = "/var/run/secrets/kubernetes.io/serviceaccount"

// Test_PlatformApiGotenbergLockdown checks that the gotenberg sidecar of platform-api gets no ServiceAccount token, runs
// restricted, serves only the pod, only converts HTML, and is pulled by tag every time, so a re-tagged image is picked up; and that b3 keeps its token.
func Test_PlatformApiGotenbergLockdown(t *testing.T) {
	dir, err := rootDir()
	if err != nil {
		t.Fatal(err)
	}

	for name, vals := range map[string]map[string]any{
		"default": {},
		"v2_only": {
			"global": map[string]any{"akp": map[string]any{"mode": "v2_only"}},
			"iam":    map[string]any{"bootstrapAdmin": map[string]any{"enabled": true}},
		},
		"openshift": {
			"distro": map[string]any{"openshift": true},
		},
	} {
		t.Run(name, func(t *testing.T) {
			sts := renderPlatformApiStatefulSet(t, filepath.Join(dir, "charts", "platform-api"), vals)
			pod := sts.Spec.Template.Spec

			if pod.AutomountServiceAccountToken == nil || *pod.AutomountServiceAccountToken {
				t.Errorf("automountServiceAccountToken = %v, want false", pod.AutomountServiceAccountToken)
			}
			checkSATokenVolume(t, pod.Volumes)

			var b3 []string
			for _, c := range append(slices.Clone(pod.InitContainers), pod.Containers...) {
				if strings.Contains(c.Image, "/b3:") {
					b3 = append(b3, c.Name)
					if !mountsAt(c, "sa-token", saTokenPath) {
						t.Errorf("container %s runs b3 but does not mount sa-token at %s", c.Name, saTokenPath)
					}
				} else if mountsAt(c, "sa-token", "") || mountsAt(c, "", saTokenPath) {
					t.Errorf("container %s does not run b3 but gets the ServiceAccount token", c.Name)
				}
			}
			// v2_only adds the bootstrap-admin init container, which also runs b3.
			if name == "v2_only" && (!slices.Contains(b3, "platform-api") || !slices.Contains(b3, "bootstrap-admin")) {
				t.Errorf("b3 containers = %v, want platform-api and bootstrap-admin", b3)
			}

			i := slices.IndexFunc(pod.Containers, func(c core.Container) bool { return c.Name == "gotenberg" })
			if i < 0 {
				t.Fatal("container gotenberg not rendered")
			}
			checkGotenberg(t, pod.Containers[i], name == "openshift")
		})
	}
}

func checkSATokenVolume(t *testing.T, volumes []core.Volume) {
	t.Helper()
	i := slices.IndexFunc(volumes, func(v core.Volume) bool { return v.Name == "sa-token" })
	if i < 0 || volumes[i].Projected == nil {
		t.Error("projected volume sa-token not rendered")
		return
	}
	// 0644 and 3607 s are what the ServiceAccount admission plugin uses for kube-api-access-*.
	if m := volumes[i].Projected.DefaultMode; m == nil || *m != 0o644 {
		t.Errorf("sa-token defaultMode = %v, want 0644", m)
	}
	var token, ca, ns bool
	for _, s := range volumes[i].Projected.Sources {
		switch {
		case s.ServiceAccountToken != nil:
			exp := s.ServiceAccountToken.ExpirationSeconds
			token = s.ServiceAccountToken.Path == "token" && exp != nil && *exp == 3607
		case s.ConfigMap != nil:
			ca = s.ConfigMap.Name == "kube-root-ca.crt"
		case s.DownwardAPI != nil:
			ns = len(s.DownwardAPI.Items) == 1 && s.DownwardAPI.Items[0].Path == "namespace"
		}
	}
	if !token || !ca || !ns {
		t.Errorf("sa-token sources: token=%v ca.crt=%v namespace=%v, want all", token, ca, ns)
	}
}

func checkGotenberg(t *testing.T, c core.Container, openshift bool) {
	t.Helper()
	if strings.Contains(c.Image, "@") || c.ImagePullPolicy != core.PullAlways {
		t.Errorf("gotenberg image %q, pull policy %q: want a tag without digest, and Always", c.Image, c.ImagePullPolicy)
	}

	for _, flag := range []string{
		"--api-bind-ip=127.0.0.1",
		"--api-disable-download-from",
		"--webhook-disable",
		"--libreoffice-disable-routes",
		"--pdf-disable-routes",
		"--pdf-disable-stages",
		"--chromium-disable-javascript",
		"--chromium-deny-private-ips",
		"--chromium-deny-public-ips",
	} {
		if !slices.Contains(c.Args, flag) {
			t.Errorf("gotenberg args %v miss %s", c.Args, flag)
		}
	}
	if len(c.Args) == 0 || c.Args[0] != "gotenberg" {
		t.Errorf("gotenberg args %v must start with the gotenberg command", c.Args)
	}

	sc := c.SecurityContext
	switch {
	case sc == nil:
		t.Error("gotenberg has no securityContext")
	case sc.AllowPrivilegeEscalation == nil || *sc.AllowPrivilegeEscalation,
		sc.RunAsNonRoot == nil || !*sc.RunAsNonRoot,
		openshift != (sc.RunAsUser == nil), // OpenShift's SCC picks the user
		sc.RunAsUser != nil && *sc.RunAsUser == 0,
		sc.ReadOnlyRootFilesystem == nil || !*sc.ReadOnlyRootFilesystem,
		sc.Capabilities == nil || !slices.Contains(sc.Capabilities.Drop, "ALL"),
		sc.SeccompProfile == nil || sc.SeccompProfile.Type != core.SeccompProfileTypeRuntimeDefault:
		t.Errorf("gotenberg securityContext %+v is not restricted with a numeric non-root user and a read-only root", *sc)
	}
	// With a read-only root, Chromium needs both to start.
	for _, dir := range []string{"/tmp", "/home/gotenberg"} {
		if !mountsAt(c, "", dir) {
			t.Errorf("gotenberg has no writable %s", dir)
		}
	}
}

// mountsAt reports whether c mounts volume name at path; an empty name or path matches any.
func mountsAt(c core.Container, name, path string) bool {
	return slices.ContainsFunc(c.VolumeMounts, func(m core.VolumeMount) bool {
		return (name == "" || m.Name == name) && (path == "" || m.MountPath == path)
	})
}

func renderPlatformApiStatefulSet(t *testing.T, chartDir string, vals map[string]any) *apps.StatefulSet {
	t.Helper()
	docs, err := renderChart(chartDir, vals, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for _, doc := range docs {
		if doc["kind"] != "StatefulSet" {
			continue
		}
		var sts apps.StatefulSet
		if err := runtime.DefaultUnstructuredConverter.FromUnstructured(doc, &sts); err != nil {
			t.Fatal(err)
		}
		return &sts
	}
	t.Fatal("StatefulSet not rendered")
	return nil
}
