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

package v1

import (
	admissionregistration "k8s.io/api/admissionregistration/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
)

const (
	ResourceKindWorkloadGuard = "WorkloadGuard"
	ResourceWorkloadGuard     = "workloadguard"
	ResourceWorkloadGuards    = "workloadguards"
)

// WorkloadGuard defines the schama for the Workload Guard chart.

// +genclient
// +genclient:skipVerbs=updateStatus
// +k8s:openapi-gen=true
// +k8s:deepcopy-gen:interfaces=k8s.io/apimachinery/pkg/runtime.Object

// +kubebuilder:object:root=true
// +kubebuilder:resource:path=workloadguards,singular=workloadguard,categories={kubeops,appscode}
type WorkloadGuard struct {
	metav1.TypeMeta   `json:",inline,omitempty"`
	metav1.ObjectMeta `json:"metadata,omitempty"`
	Spec              WorkloadGuardSpec `json:"spec,omitempty"`
}

// WorkloadGuardSpec is the schema for the Workload Guard chart values file
type WorkloadGuardSpec struct {
	//+optional
	NameOverride string `json:"nameOverride"`
	//+optional
	FullnameOverride string `json:"fullnameOverride"`
	// Namespaces whose pods and workloads only the trusted requesters may create or change
	Namespaces []string `json:"namespaces"`
	// TrustedUsernames may create and change pods and workloads in Namespaces
	TrustedUsernames []string `json:"trustedUsernames"`
	// TrustedGroups may create and change pods and workloads in Namespaces, including bare pods
	TrustedGroups []string `json:"trustedGroups"`
	// ValidationActions of the ValidatingAdmissionPolicyBinding
	ValidationActions []admissionregistration.ValidationAction `json:"validationActions"`
}

// +k8s:deepcopy-gen:interfaces=k8s.io/apimachinery/pkg/runtime.Object

// WorkloadGuardList is a list of WorkloadGuards
type WorkloadGuardList struct {
	metav1.TypeMeta `json:",inline"`
	metav1.ListMeta `json:"metadata,omitempty"`
	// Items is a list of WorkloadGuard CRD objects
	Items []WorkloadGuard `json:"items,omitempty"`
}
