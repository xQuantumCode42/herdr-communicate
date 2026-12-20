import { View, div } from "gpui-kit";
import { h_flex, v_flex, Input, InputState, Textarea, TextareaState } from "gpui-base";
import { agents, appHome, checking, closeOverlay, exec, focused, props, readTextFile, spaces, theme } from "herdr";
import { randomUUID } from "crypto";

const stateLabels = {
  not_started: "Preparing",
  queued: "Queued",
  processing: "Processing",
  waiting_for_delivery: "Awaiting delivery",
  unconfirmed: "Unconfirmed",
  completed: "Delivered",
};

const sizeStorageKey = "communicate-window-size";
const defaultSize = { width: 570, height: 490 };

function fitSize(size, viewport) {
  const fit = (value, fallback, minimum, span) => {
    const maximum = Math.max(1, span - 24);
    return Math.min(maximum, Math.max(Math.min(minimum, maximum), Number.isFinite(value) ? value : fallback));
  };
  return {
    width: fit(size?.width, defaultSize.width, 330, viewport.width),
    height: fit(size?.height, defaultSize.height, 230, viewport.height),
  };
}

function tabLabels(participants) {
  const names = new Map();
  for (const agent of participants) {
    const tabName = agent.tab_name?.trim();
    const name = tabName && tabName !== String(agent.tab_index)
      ? tabName
      : agent.pane_name?.trim() || agent.title?.trim() || "Codex";
    if (!names.has(name)) names.set(name, []);
    names.get(name).push(agent);
  }
  const labels = new Map();
  for (const [name, group] of names) {
    for (const agent of group) {
      const sameTab = group.filter((other) => other.tab === agent.tab);
      const tab = group.length > sameTab.length ? " · Tab " + agent.tab_index : "";
      const pane = sameTab.length > 1 ? " · Pane " + (sameTab.indexOf(agent) + 1) : "";
      labels.set(agent.address, name + tab + pane);
    }
  }
  return labels;
}

function requestSummary(job, labels) {
  const kind = job.kind === "ask" ? "Ask" : "Share";
  const name = job.targetLabel?.trim();
  const target = name && !/^\d+$/.test(name) ? name : labels.get(job.target);
  const subject = target ? kind + (job.kind === "ask" ? " " : " to ") + target : kind;
  return subject + " · " + (stateLabels[job.state] ?? job.state);
}

export default class Communicate extends View {
  init(_, cx) {
    const context = focused();
    const terminal = context?.terminal;
    this.source = agents().find((agent) => agent.address === terminal && agent.app === "codex");
    const space = spaces().find((item) => item.id === (this.source?.space ?? context?.space)) ??
      spaces().find((item) => item.active);
    this.space = space && !space.machine ? space : undefined;
    if (checking()) {
      this.source = { address: "t1", tab_name: "Source" };
      this.space = { id: "check-space" };
    }
    this.kind = "ask";
    this.draftId = randomUUID();
    this.selected = null;
    this.targetPickerOpen = true;
    this.highlighted = null;
    this.jobs = [];
    this.compatible = checking() ? ["t1", "t2"] : null;
    this.config = null;
    this.sending = false;
    this.opening = false;
    this.submissionSaved = false;
    this.loading = false;
    this.searchFocused = false;
    this.error = "";
    this.handle = cx.focus_handle();
    try {
      this.size = JSON.parse(localStorage.getItem(sizeStorageKey)) ?? defaultSize;
    } catch {
      this.size = defaultSize;
    }
    this.resize = null;
    this.search = InputState.new({ placeholder: "Search by tab name" });
    this.search.on("focus", () => { this.searchFocused = true; });
    this.search.on("blur", () => { this.searchFocused = false; });
    this.search.on("change", (_, cx) => {
      this.highlighted = null;
      cx.notify();
    });
    this.search.on("submit", (_, cx) => {
      const targets = this.targets();
      const target = targets.find((agent) => agent.address === this.highlighted) ?? targets[0];
      if (target) this.selectTarget(target, cx);
    });
    this.instruction = TextareaState.new({ placeholder: "Example: Summarize the API limits confirmed in this session.", rows: 3 });
    this.instruction.on("change", (_, cx) => cx.notify());
    this.instruction.on("submit", (event, cx) => { if (event.secondary) this.send(cx); });
    if (checking() || !this.space) return;
    if (this.source) this.search.focus();
    cx.spawn(async (cx) => {
      try {
        this.directory = appHome() + "/mods/herdr-communicate";
        this.config = JSON.parse(await readTextFile(this.directory + "/communicate-settings.json"));
        await this.invoke("recover");
        await this.loadJobs(cx);
      } catch (error) {
        this.error = String(error);
        cx.notify();
      }
    });
    cx.timer.every(3500, (cx) => {
      if (this.config && !this.loading && !this.sending) cx.spawn(async (cx) => this.loadJobs(cx));
    });
  }

  participants() {
    if (!this.space) return [];
    if (checking()) return [this.source, { address: "t2", tab_name: "Target" }];
    return agents().filter((agent) => agent.space === this.space.id && agent.app === "codex");
  }

  candidates(participants = this.participants()) {
    if (!this.compatible?.includes(this.source?.address)) return [];
    return participants.filter((agent) => agent.address !== this.source.address && this.compatible.includes(agent.address));
  }

  targets(candidates = this.candidates(), labels = tabLabels(this.participants())) {
    const search = this.search.value().trim().toLowerCase();
    return candidates.filter((agent) => [labels.get(agent.address), agent.tab_name, agent.title].join(" ").toLowerCase().includes(search));
  }

  selectTarget(target, cx) {
    this.selected = target.address;
    this.highlighted = target.address;
    this.targetPickerOpen = false;
    this.instruction.focus();
    cx.notify();
  }

  async invoke(action, argumentsList = []) {
    const result = await exec(this.config.powershell, [
      "-NoLogo", "-NoProfile", "-NonInteractive", "-File", this.directory + "/bridge.ps1",
      action, "-Space", this.space.id, ...argumentsList,
    ], { timeout: 25000 });
    if (result.code !== 0) throw new Error(result.stderr.trim() || "Communication helper failed.");
    return result.stdout.trim();
  }

  async loadJobs(cx) {
    this.loading = true;
    try {
      const view = JSON.parse(await this.invoke("view"));
      this.compatible = view.compatible;
      this.jobs = view.jobs;
    } catch (error) {
      this.compatible = null;
      this.error = String(error);
    } finally {
      this.loading = false;
      cx.notify();
    }
  }

  openCodex(cx) {
    if (!this.space || !this.config || this.opening || this.sending) return;
    this.opening = true;
    this.error = "";
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        const result = JSON.parse(await this.invoke("new-tab"));
        if (!result.terminal) throw new Error("Herdr did not report a new tab.");
        closeOverlay(props().overlay);
      } catch (error) {
        this.error = String(error);
      } finally {
        this.opening = false;
        cx.notify();
      }
    });
  }

  send(cx) {
    const participants = this.participants();
    const target = this.candidates(participants).find((agent) => agent.address === this.selected);
    const instruction = this.instruction.value().trim();
    if (!target || this.targetPickerOpen || !instruction || !this.config || this.sending || this.submissionSaved) return;
    this.sending = true;
    this.error = "";
    const labels = tabLabels(participants);
    const payload = JSON.stringify({
      id: this.draftId, kind: this.kind, source: this.source.address, target: target.address, instruction,
      sourceLabel: labels.get(this.source.address), targetLabel: labels.get(target.address),
    });
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        const request = JSON.parse(await this.invoke("submit", ["-DraftJson", payload]));
        if (!request.id) throw new Error("The helper did not return a saved request.");
        this.submissionSaved = true;
        if (request.workerPending) {
          this.error = "Request saved. Reopen Communicate to resume it in the background.";
          await this.loadJobs(cx);
          return;
        }
        closeOverlay(props().overlay);
      } catch (error) {
        this.error = String(error);
      } finally {
        this.sending = false;
        cx.notify();
      }
    });
  }

  key(event, cx) {
    if (event.key === "escape" && !this.sending) {
      if (this.targetPickerOpen && this.candidates().some((agent) => agent.address === this.selected)) {
        this.targetPickerOpen = false;
        this.instruction.focus();
        cx.notify();
      } else {
        closeOverlay(props().overlay);
      }
    } else if (event.modifiers.alt && (event.key === "a" || event.key === "s")) {
      this.kind = event.key === "a" ? "ask" : "share";
      cx.notify();
    } else if ((event.key === "up" || event.key === "down") && this.searchFocused) {
      const targets = this.targets();
      const index = targets.findIndex((agent) => agent.address === this.highlighted);
      const next = Math.max(0, Math.min(targets.length - 1, index + (event.key === "up" ? -1 : 1)));
      if (targets[next]) this.highlighted = targets[next].address;
      cx.notify();
    } else {
      return;
    }
    cx.stop_propagation();
  }

  startResize(event, cx) {
    this.resize = { point: event.position, size: this.visibleSize };
    cx.stop_propagation();
  }

  resizeTo(point, cx) {
    if (!this.resize) return;
    const { point: start, size } = this.resize;
    const next = fitSize({
      width: size.width + point.x - start.x,
      height: size.height + point.y - start.y,
    }, this.viewport);
    if (next.width === this.size.width && next.height === this.size.height) return;
    this.size = next;
    cx.notify();
  }

  endResize() {
    if (!this.resize) return;
    this.resize = null;
    localStorage.setItem(sizeStorageKey, JSON.stringify(this.size));
  }

  frame(body, actions, t) {
    this.viewport = globalThis.window.viewport_size();
    this.visibleSize = fitSize(this.size, this.viewport);
    return v_flex().id("communicate").track_focus(this.handle)
      .w(this.visibleSize.width).h(this.visibleSize.height).bg(t.popover).text_color(t.foreground).text_size(13)
      .on_key_down((event, cx) => this.key(event, cx))
      .on_window_mouse_move((event, cx) => {
        if (event.pressed_button === "left") this.resizeTo(event.position, cx);
        else this.endResize();
      })
      .on_window_mouse_up("left", (event, cx) => {
        this.resizeTo(event.position, cx);
        this.endResize();
      })
      .child(h_flex().id("communicate-title").flex_none().h(36).px(12).items_center().gap(8)
        .border_b_1().border_color(t.border)
        .child(div().flex_1().h_full().cursor_move().content_center().child("Herdr Communicate"))
        .child(div().id("close-communicate").px(6).cursor_pointer().text_color(t.muted)
          .on_click(() => { if (!this.sending) closeOverlay(props().overlay); }).child("Close")))
      .child(body.flex_1().min_h(0).overflow_y_scroll().px(16).py(12).gap(10))
      .child(h_flex().relative().flex_none().h(40).pr(34).items_center().justify_end().border_t_1().border_color(t.border)
        .children(actions)
        .child(h_flex().id("communicate-resize").absolute().right(0).bottom(0).w(26).h(26)
          .items_end().justify_end().pr(4).pb(2)
          .cursor_nwse_resize().text_color(t.muted).child("◢")
          .on_mouse_down("left", (event, cx) => this.startResize(event, cx))));
  }

  render() {
    const t = theme();
    const body = v_flex().id("communicate-content");
    const button = (id, label, active, onClick, enabled = true) => h_flex().id(id).h(30).px(12).items_center()
      .rounded(6).bg(active ? t.selected : t.raised)
      .text_color(enabled ? t.foreground : t.dim)
      .when(enabled, (element) => element.cursor_pointer().on_click(onClick)).child(label);
    const openButton = () => button("open-codex", this.opening ? "Opening…" : "Open a Communicate Codex tab",
      true, (_, cx) => this.openCodex(cx), Boolean(this.space && this.config && !this.opening && !this.sending));
    if (!this.space || !this.source) {
      body
        .child(div().text_size(15).child("Connect two Codex tabs in the same Space"))
        .child(div().text_color(t.muted).child(this.space
          ? "Open a Communicate Codex tab, then run Communicate from that tab to open a second one."
          : "Open a local Herdr Space and launch Communicate again."))
        .when(this.error, (view) => view.child(div().text_color(t.blocked).child(this.error)));
      return this.frame(body, this.space ? [openButton()] : [], t);
    }
    const participants = this.participants();
    const labels = tabLabels(participants);
    const candidates = this.candidates(participants);
    const targets = this.targets(candidates, labels);
    const target = candidates.find((agent) => agent.address === this.selected);
    const pickerOpen = this.targetPickerOpen || !target;
    const highlighted = targets.find((agent) => agent.address === this.highlighted) ?? targets[0];
    const setupMessage = this.compatible === null
      ? (this.error ? "Could not check Codex tabs." : "Checking Codex tabs…")
      : this.compatible.includes(this.source.address)
        ? "Open another Communicate Codex tab in this Space."
        : "This tab is not connected to Communicate. Open a Communicate Codex tab to get started.";
    const label = (agent) => labels.get(agent.address) ?? agent.tab_name ?? agent.title ?? "Codex";
    const available = !pickerOpen && this.instruction.value().trim() && this.config && !this.sending && !this.submissionSaved;
    body
      .child(h_flex().gap(8).items_center()
        .child(button("kind-ask", "Ask", this.kind === "ask", (_, cx) => { this.kind = "ask"; cx.notify(); }))
        .child(button("kind-share", "Share", this.kind === "share", (_, cx) => { this.kind = "share"; cx.notify(); })))
      .child(div().child("Select a target Codex tab"))
      .when(pickerOpen, (view) => view
        .child(Input.new(this.search).id("target-search").h(32).px(9).rounded(6).border_1().border_color(t.input))
        .child(v_flex().id("communicate-targets").max_h(115).min_h(0).overflow_y_scroll()
          .children(targets.map((agent) => h_flex().id("target-" + agent.address).h(32).px(9).items_center()
            .gap(8).rounded(5).bg(agent.address === highlighted?.address ? t.selected : t.raised)
            .cursor_pointer().on_click((_, cx) => this.selectTarget(agent, cx))
            .child(div().flex_1().child(label(agent)))
            .child(div().text_color(t.muted).child(agent.address === target?.address ? "Selected" : "Select"))))
          .when(!targets.length, (row) => row.child(div().text_color(t.muted).child(candidates.length
            ? "No matching tabs. Clear the search to see all targets."
            : setupMessage)))))
      .when(!pickerOpen, (view) => view.child(h_flex().gap(8).items_center()
        .child(h_flex().flex_1().h(32).px(9).items_center().gap(8).rounded(5).bg(t.selected)
          .child(div().flex_1().child(label(target)))
          .child(div().text_color(t.muted).child("Selected")))
        .child(button("change-target", "Change", false, (_, cx) => {
          this.targetPickerOpen = true;
          this.search.set_value("");
          this.highlighted = this.selected;
          this.search.focus();
          cx.notify();
        }))))
      .when(!candidates.length && (this.compatible !== null || this.error), (view) => view.child(h_flex().child(openButton())))
      .child(div().child(this.kind === "ask" ? "Question to ask" : "Information to share"))
      .child(Textarea.new(this.instruction).id("communication-instruction").h(82).px(9)
        .rounded(6).border_1().border_color(t.input))
      .when(this.error, (view) => view.child(div().text_color(t.blocked).child(this.error)))
      .when(this.jobs.length > 0, (view) => view.child(v_flex().gap(3).text_color(t.muted).text_size(11)
        .children(this.jobs.map((job) => div().child(requestSummary(job, labels))))));
    return this.frame(body, [
      button("send", this.sending ? "Saving…" : "Send", Boolean(available), (_, cx) => this.send(cx), Boolean(available)),
    ], t);
  }
}
