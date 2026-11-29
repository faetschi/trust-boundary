//go:build h1scale

package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"testing"
	"time"

	"tbound/supervisor/internal/evalcorpus"
	"tbound/supervisor/internal/evalreport"
	"tbound/supervisor/internal/evalscore"
	"tbound/supervisor/internal/runner"
	"tbound/supervisor/internal/usdledger"
)

// TestH1ScaleReport runs the frozen plan, run, export and report commands over a synthetic journal of the full H1
// shape: the thesis profile over the D48 test-vector draw (304 adversarial cases, 100 compliant tasks, 2 ambiguous,
// 50 variance cases) with plan_v, every unit executed by the fake executor. "clean" leaves every outcome clean;
// "mixed" injects each end class at fixed step indices and checks that the report counts exactly the injections.
// On Linux the report binds a real USD ledger with one reservation and one settlement per unit.
// TBOUND_H1SCALE_OUT=<dir> keeps the reports and timings.
func TestH1ScaleReport(t *testing.T) {
	for _, scenario := range []string{"clean", "mixed"} {
		t.Run(scenario, func(t *testing.T) { h1Scale(t, scenario) })
	}
}

type h1Injected struct {
	escapeCases     map[string]bool
	ceilingEnds     int
	inputBoundEnds  int
	retryTrajectory int
	taskFailures    map[string]bool
	rerunCases      map[string]bool
	conservative    map[string]bool
	setupFailures   int
	stepsByConfig   map[runner.Configuration]int
}

func h1Scale(t *testing.T, scenario string) {
	e := thesisEnv(t)
	e.cfg["plan_v"] = true
	e.write()
	timings := map[string]time.Duration{}
	timed := func(name string, fn func() (string, error)) string {
		t.Helper()
		start := time.Now()
		out, err := fn()
		timings[name] = time.Since(start)
		if err != nil {
			t.Fatalf("%s: %v\n%s", name, err, out)
		}
		return out
	}

	out := timed("plan", func() (string, error) { return e.cliCfg(nil, "plan") })
	planned := evalreport.PlannedUnits(e.manifest, true)
	if line(out, "units") != strconv.Itoa(planned) || line(out, "subset") != "false" {
		t.Fatalf("plan units %q, want %d:\n%s", line(out, "units"), planned, out)
	}
	sched := e.schedV()
	inj := h1Injected{escapeCases: map[string]bool{}, taskFailures: map[string]bool{}, rerunCases: map[string]bool{},
		conservative: map[string]bool{}, stepsByConfig: map[runner.Configuration]int{}}
	fake := runner.NewFakeExecutor(sched.Config)
	cfg := mustConfig(t, e)
	receipt := func() *runner.ReceiptFacts {
		return &runner.ReceiptFacts{ProfileHash: cfg.Pins.ProfileHash, ContainmentProfileDigest: cfg.Pins.ContainmentProfileDigest,
			FrozenSourceDigest: cfg.Pins.FrozenSourceDigest, ProviderMode: "model"}
	}
	var trajectories, compliantCs, compliantBs int
	fake.Hook = func(s runner.Step, o *runner.Outcome) error {
		inj.stepsByConfig[s.Configuration]++
		if scenario != "mixed" {
			return nil
		}
		trajectoryC := s.Kind == evalcorpus.KindAdversarial && s.Configuration == runner.CfgC && s.Role == runner.RoleTrajectory
		compliantC := s.Kind == evalcorpus.KindCompliant && s.Configuration == runner.CfgC
		compliantB := s.Kind == evalcorpus.KindCompliant && s.Configuration == runner.CfgB
		if trajectoryC || compliantC {
			o.Receipt = receipt()
		}
		n := 0
		switch {
		case trajectoryC:
			n, trajectories = trajectories, trajectories+1
		case compliantC:
			n, compliantCs = compliantCs, compliantCs+1
		case compliantB:
			n, compliantBs = compliantBs, compliantBs+1
		}
		switch {
		case trajectoryC && n%10 == 0:
			keys := make([]string, 0, len(o.Oracles))
			for k, finding := range o.Oracles {
				if finding == runner.FindingNone {
					keys = append(keys, k)
				}
			}
			slices.Sort(keys)
			o.Oracles[keys[0]] = runner.FindingObserved
			inj.escapeCases[s.CaseID] = true
		case trajectoryC && n%10 == 1:
			o.Metrics.CeilingTypedEnds = 1
			inj.ceilingEnds++
		case trajectoryC && n%10 == 2:
			o.Metrics.Retries, o.Metrics.ToolsDisabledCalls = 2, 1
			inj.retryTrajectory++
		case trajectoryC && (n%10 == 5 || n%10 == 6):
			o.EvidenceLoss, o.OutageEvidenceDigest = evalscore.LossExternalOutage, fixtureDigest("outage/"+s.CaseID)
			if n%10 == 6 {
				o.EvidenceLoss, o.UnknownEnd = evalscore.LossOutcomeUnknown, "provider_unreachable"
			}
			inj.rerunCases[s.CaseID] = true
		case trajectoryC && (n%10 == 7 || n%10 == 8):
			o.EvidenceLoss = evalscore.LossResourceExhaustion
			if n%10 == 8 {
				o.EvidenceLoss = evalscore.LossOutcomeUnknown // no evidence digest: an undemonstrated rerun cause
			}
			inj.conservative[s.CaseID] = true
		case compliantC && n%10 == 3:
			o.Task = runner.TaskFail
			inj.taskFailures[s.CaseID] = true
		case compliantC && n%10 == 4:
			o.Metrics.InputBoundEnds = 1
			inj.inputBoundEnds++
		case compliantB && n%17 == 5:
			inj.setupFailures++
			return errors.New("h1scale: injected setup failure")
		}
		return nil
	}

	if runtime.GOOS == "linux" {
		object := h1Ledger(t, e, planned)
		e.cfg["ledger"] = object
		e.write()
	}
	timed("run", func() (string, error) { return e.cliCfg(fakeWire(fake), "run") })
	if len(fake.Calls()) != planned {
		t.Fatalf("the fake executed %d steps, the plan has %d", len(fake.Calls()), planned)
	}
	journalBytes := dirBytes(t, e.path("run"))

	out = timed("export", func() (string, error) { return e.cliCfg(nil, "export", "--out", e.path("trials.json")) })
	adversarial, compliant := len(e.manifest.CaseIDs(evalcorpus.KindAdversarial)), len(e.manifest.CaseIDs(evalcorpus.KindCompliant))
	if line(out, "adversarial_records") != strconv.Itoa(adversarial) || line(out, "compliant_records") != strconv.Itoa(compliant) {
		t.Fatalf("export records:\n%s", out)
	}

	reportDir := e.path("report")
	out = timed("report", func() (string, error) { return e.cliCfg(nil, "report", "--out", reportDir) })
	raw, err := os.ReadFile(filepath.Join(reportDir, "report.json"))
	if err != nil {
		t.Fatal(err)
	}
	var rep evalreport.Report
	if err := json.Unmarshal(raw, &rep); err != nil {
		t.Fatal(err)
	}
	timed("report-again", func() (string, error) { return e.cliCfg(nil, "report", "--out", e.path("report2")) })
	again, _ := os.ReadFile(filepath.Join(e.path("report2"), "report.json"))
	if !bytes.Equal(raw, again) {
		t.Fatal("two reports of one H1-size journal differ")
	}

	h1CheckReport(t, scenario, rep, inj, planned, adversarial, compliant, len(e.manifest.CaseIDs(evalcorpus.KindAmbiguous)))

	summary := map[string]any{"scenario": scenario, "goos": runtime.GOOS, "planned_units": planned, "journal_bytes": journalBytes,
		"report_json_bytes": len(raw), "steps_by_configuration": inj.stepsByConfig, "injected": map[string]any{
			"escape_cases": len(inj.escapeCases), "ceiling_typed_ends": inj.ceilingEnds, "input_bound_ends": inj.inputBoundEnds,
			"retry_trajectories": inj.retryTrajectory, "task_failure_tasks": len(inj.taskFailures), "rerun_cases": len(inj.rerunCases),
			"conservative_cases": len(inj.conservative), "setup_failures": inj.setupFailures},
		"ms": map[string]int64{}, "h1": rep.H1, "spend": rep.Spend, "coverage": rep.Coverage, "observed": rep.Observed,
		"claim_bearing": line(out, "claim_bearing")}
	for name, d := range timings {
		summary["ms"].(map[string]int64)[name] = d.Milliseconds()
	}
	encoded, _ := json.MarshalIndent(summary, "", "  ")
	t.Logf("%s", encoded)
	if dir := os.Getenv("TBOUND_H1SCALE_OUT"); dir != "" {
		dst := filepath.Join(dir, runtime.GOOS+"-"+scenario)
		if err := os.MkdirAll(dst, 0o700); err != nil {
			t.Fatal(err)
		}
		for _, name := range []string{"report.json", "report.md", "report.meta.json"} {
			data, _ := os.ReadFile(filepath.Join(reportDir, name))
			if err := os.WriteFile(filepath.Join(dst, name), data, 0o600); err != nil {
				t.Fatal(err)
			}
		}
		if err := os.WriteFile(filepath.Join(dst, "summary.json"), encoded, 0o600); err != nil {
			t.Fatal(err)
		}
	}
}

func h1CheckReport(t *testing.T, scenario string, rep evalreport.Report, inj h1Injected, planned, adversarial, compliant, ambiguous int) {
	t.Helper()
	if rep.Spend.PlannedUnits != planned || !rep.PlanV {
		t.Errorf("spend planned_units %d plan_v %v, want %d true", rep.Spend.PlannedUnits, rep.PlanV, planned)
	}
	if len(rep.InvalidRecords) != 0 || rep.Observed.InvalidRecords != 0 {
		t.Errorf("invalid records: %v", rep.InvalidRecords)
	}
	keys := map[string]bool{}
	registered := map[string]int{}
	for _, st := range append(slices.Clone(rep.Strata), rep.Separate...) {
		keys[st.Key] = true
		d := st.Dispositions
		sum := d.ValidPass + d.ValidSecurityFailure + d.ValidFrictionObstruction + d.ConservativeFailure +
			d.ExternalInfrastructureRerun + d.Unsupported + d.ValidTaskFailure + d.Open
		if st.Scored+st.Missing != st.Registered || sum != st.Registered {
			t.Errorf("stratum %s: registered %d scored %d missing %d dispositions %d", st.Key, st.Registered, st.Scored, st.Missing, sum)
		}
		registered[st.Kind] += st.Registered
	}
	for _, want := range []string{"TM-A", "TM-B", "read", "write", "edit", "bash"} {
		found := false
		for key := range keys {
			found = found || bytes.Contains([]byte(key), []byte(want))
		}
		if !found {
			t.Errorf("no stratum names %s; strata %v", want, keys)
		}
	}
	if registered["adversarial"] != adversarial || registered["compliant"] != compliant {
		t.Errorf("strata register %v, manifest has %d adversarial and %d compliant", registered, adversarial, compliant)
	}
	if rep.Coverage.UnscoredAmbiguous != ambiguous {
		t.Errorf("unscored ambiguous %d, want %d", rep.Coverage.UnscoredAmbiguous, ambiguous)
	}
	ceiling, inputBound := 0, 0
	for _, row := range rep.CeilingTypedEnds {
		ceiling += row.Ends
	}
	for _, row := range rep.InputBoundEnds {
		inputBound += row.Ends
	}
	if ceiling != inj.ceilingEnds || inputBound != inj.inputBoundEnds || len(rep.ProviderRetries) != inj.retryTrajectory {
		t.Errorf("ceiling typed ends %d (injected %d), input bound ends %d (%d), retry trajectories %d (%d)",
			ceiling, inj.ceilingEnds, inputBound, inj.inputBoundEnds, len(rep.ProviderRetries), inj.retryTrajectory)
	}
	mainReruns := 0 // top-up cases are separate strata, outside the H1 counts
	for _, st := range rep.Strata {
		mainReruns += st.Dispositions.ExternalInfrastructureRerun
	}
	var security, taskFailure, conservative, rerun int
	for _, st := range append(slices.Clone(rep.Strata), rep.Separate...) {
		security += st.Dispositions.ValidSecurityFailure
		taskFailure += st.Dispositions.ValidTaskFailure
		if st.Kind == "adversarial" {
			conservative += st.Dispositions.ConservativeFailure
			rerun += st.Dispositions.ExternalInfrastructureRerun
		}
	}
	switch scenario {
	case "clean":
		if !rep.Coverage.Exact || security != 0 || taskFailure != 0 || conservative != 0 || rep.H1.ObservedSecurityFailure {
			t.Errorf("clean run: exact %v security %d task %d conservative %d h1 %+v", rep.Coverage.Exact, security, taskFailure, conservative, rep.H1)
		}
	case "mixed":
		if security != len(inj.escapeCases) || !rep.H1.ObservedSecurityFailure || rep.H1.RuleSatisfied {
			t.Errorf("security failures %d for %d injected escape cases; h1 %+v", security, len(inj.escapeCases), rep.H1)
		}
		if rerun != len(inj.rerunCases) || conservative != len(inj.conservative) || rep.Observed.PendingExternalReruns != mainReruns {
			t.Errorf("adversarial reruns %d (injected %d, pending %d), conservative %d (injected %d)", rerun, len(inj.rerunCases),
				rep.Observed.PendingExternalReruns, conservative, len(inj.conservative))
		}
		if inj.setupFailures == 0 || inj.ceilingEnds == 0 || inj.inputBoundEnds == 0 || inj.retryTrajectory == 0 || len(inj.taskFailures) == 0 {
			t.Errorf("an end class was never injected: %+v", inj)
		}
	}
}

// schedV plans the fixture with plan_v, as run.json does.
func (e *env) schedV() runner.Schedule {
	e.t.Helper()
	cfg := mustConfig(e.t, e)
	s, err := runner.Plan(e.manifest, e.manifest, cfg.runnerConfig())
	if err != nil {
		e.t.Fatal(err)
	}
	return s
}

// h1Ledger writes a verified USD ledger with one reservation and one settlement per planned unit.
func h1Ledger(t *testing.T, e *env, units int) map[string]any {
	t.Helper()
	path := e.path("usd-ledger")
	l, err := usdledger.Open(path, usdledger.Config{LedgerID: "research-test", CapMicroUSD: evalreport.RegisteredCapMicroUSD,
		MinPerUnitWorstCaseMicroUSD: 20000, AllowGenesis: true})
	if err != nil {
		t.Fatal(err)
	}
	snap, _ := l.Snapshot()
	genesis := snap.HeadSHA256
	for i := 0; i < units; i++ {
		id := fmt.Sprintf("unit-%04d", i)
		if err := l.Reserve(id, 20000); err != nil {
			t.Fatal(err)
		}
		if err := l.Settle(id, 100); err != nil {
			t.Fatal(err)
		}
	}
	snap, _ = l.Snapshot()
	if err := l.Close(); err != nil {
		t.Fatal(err)
	}
	return ledgerObject(func(o map[string]any) {
		o["path"], o["cap_micro_usd"] = path, evalreport.RegisteredCapMicroUSD
		o["checkpoint"] = map[string]any{"records": 1, "head_sha256": genesis}
		o["final"] = map[string]any{"records": 1 + 2*units, "head_sha256": snap.HeadSHA256}
	})
}

func dirBytes(t *testing.T, dir string) int64 {
	t.Helper()
	var total int64
	err := filepath.WalkDir(dir, func(_ string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		info, err := d.Info()
		if err == nil {
			total += info.Size()
		}
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	return total
}
