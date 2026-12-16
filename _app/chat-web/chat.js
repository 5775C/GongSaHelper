(() => {
  "use strict";
  const exportPayload = location.protocol === "file:" ? document.querySelector("#export-data") : null;
  const host = exportPayload ? null : window.chrome?.webview;
  const md = window.markdownit({html: false, linkify: false, breaks: true});
  const safe = md.utils.escapeHtml;
  // The app accepts only explicitly verified app references. Model URLs are inert text.
  md.renderer.rules.image = (tokens, i, _opts, env) => {
    const token = tokens[i];
    const alt = token.content || "";
    const src = /^\.\.\/_app\/chat-web\/help-images\/([a-z0-9-]{1,48}\.png)$/.exec(token.attrGet("src") || "");
    const png = src && env?.manualImages && Object.hasOwn(env.manualImages, src[1]) ? env.manualImages[src[1]] : "";
    if (typeof png !== "string" || png.length > 700000 || !/^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$/.test(png)) return safe(alt);
    const caption = src[1] === "overtime-stop.png" ? "" : '<span class="manual-caption">' + safe(alt) + '</span>';
    return '<span class="manual-figure"><img src="data:image/png;base64,' + png + '" alt="' + safe(alt) +
      '">' + caption + '</span>';
  };
  md.renderer.rules.link_open = () => "";
  md.renderer.rules.link_close = () => "";
  const thread = document.querySelector("#thread");
  const empty = document.querySelector("#empty");
  const latest = document.querySelector("#latest");
  const bottom = () => window.scrollTo(0, document.documentElement.scrollHeight);
  const nearBottom = () => document.documentElement.scrollHeight - window.scrollY - window.innerHeight < 90;
  const onScroll = () => latest.hidden = nearBottom();
  window.addEventListener("scroll", onScroll, {passive:true});
  window.addEventListener("resize", onScroll);
  latest.addEventListener("click", bottom);
  function make(tag, css, txt) {
    const n = document.createElement(tag);
    if (css) n.className = css;
    if (txt !== undefined) n.textContent = txt;
    return n;
  }
  function referenceButton(token, label) {
    if (exportPayload || location.hostname === "print.artcraft.invalid") {
      const n = make("span", "ref", label);
      n.dataset.refToken = token;
      return n;
    }
    const b = make("button", "ref", label);
    b.type = "button";
    b.dataset.refToken = token;
    b.title = "더블클릭 또는 Enter로 열기";
    const open = () => host?.postMessage("ref:" + token);
    b.addEventListener("dblclick", e => { if (e.button === 0) open(); });
    b.addEventListener("click", e => { if (e.detail === 0) open(); });
    return b;
  }
  function attachPdfEvidence(d) {
    if (typeof d.token !== "string" || !/^[0-9a-f]{32}$/.test(d.token) ||
        typeof d.label !== "string" || !d.label || d.label.length > 170 ||
        typeof d.png !== "string" || d.png.length > 934000 || !/^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$/.test(d.png) ||
        !Number.isInteger(d.width) || d.width < 1 || d.width > 3000 ||
        !Number.isInteger(d.height) || d.height < 1 || d.height > 3000) return;
    const link = thread.querySelector('[data-ref-token="' + d.token + '"]');
    if (!link || link.dataset.hasExcerpt) return;
    link.dataset.hasExcerpt = "true";
    const stick = nearBottom();
    const card = make("figure", "pdf-excerpt");
    const img = make("img");
    img.alt = "PDF 원본 발췌: " + d.label.replace(/ 원본 열기$/, "");
    img.width = d.width;
    img.height = d.height;
    img.decoding = "async";
    img.src = "data:image/png;base64," + d.png;
    const caption = make("figcaption");
    const original = referenceButton(d.token, d.label);
    original.dataset.hasExcerpt = "true";
    caption.append(make("span", "pdf-excerpt-tag", "PDF 원본 발췌"), original);
    card.append(img, caption);
    const para = link.parentElement;
    if (para.tagName === "P" && para.childElementCount === 1 && para.textContent.trim() === link.textContent && !para.closest("table")) {
      para.replaceWith(card);
    } else {
      const block = link.closest("table") || link.closest("p,blockquote,ul,ol,h1,h2,h3,h4,h5,h6") || link.closest(".reply").lastElementChild;
      if (block) {
        let after = block;
        while (after.nextElementSibling?.matches("figure.pdf-excerpt")) after = after.nextElementSibling;
        after.after(card);
      } else {
        link.closest(".reply").append(card);
      }
    }
    if (stick) bottom();
    onScroll();
  }
  function decorate(root, refs) {
    const nodes = [];
    const it = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let n; n = it.nextNode();) if (n.nodeValue.includes("ACREF")) nodes.push(n);
    for (const n of nodes) {
      const bits = n.nodeValue.split(/(ACREF[0-9a-f]{32}END)/g);
      const fragment = document.createDocumentFragment();
      for (const part of bits) {
        if (!part) continue;
        const token = /^ACREF([0-9a-f]{32})END$/.exec(part)?.[1];
        const entry = token && Object.hasOwn(refs,token) ? refs[token] : null;
        if (!entry) { fragment.append(document.createTextNode(part)); continue; }
        if (!entry.active || n.parentElement.closest("code, pre")) { fragment.append(document.createTextNode(entry.label)); continue; }
        fragment.append(referenceButton(token, entry.label));
      }
      n.replaceWith(fragment);
    }
  }
  let activity = null;
  function clearActivity(id) {
    if (!activity || (id && activity.id !== id)) return;
    activity.node.remove();
    activity = null;
    empty.hidden = !!thread.querySelector(".turn, .help-manual");
    onScroll();
  }
  function showActivity(d) {
    if (typeof d.id !== "string" || !/^[0-9a-f]{12}$/.test(d.id) ||
        typeof d.text !== "string" || !d.text.trim() || d.text.length > 400 ||
        !["running", "stopped", "failed"].includes(d.outcome)) return;
    const stick = nearBottom();
    if (!activity || activity.id !== d.id) {
      clearActivity();
      const node = make("section","chat-activity");
      const text = make("div","chat-activity-text");
      const elapsed = make("span","chat-activity-time");
      text.setAttribute("role","status");
      elapsed.setAttribute("aria-hidden","true");
      node.append(text,elapsed);
      thread.append(node);
      activity = {id:d.id,node,text,elapsed};
    }
    activity.node.dataset.outcome = d.outcome;
    if (activity.text.textContent !== d.text) activity.text.textContent = d.text;
    activity.elapsed.textContent = typeof d.elapsed === "string" && /^\d{2}:\d{2}:\d{2}$/.test(d.elapsed) ? d.elapsed : "";
    empty.hidden = true;
    if (stick) bottom();
    onScroll();
  }
  function append(data) {
    const stick = nearBottom();
    const turn = make("section","turn");
    if (data.question && !data.system) {
      const q = make("div","question");
      q.setAttribute("aria-label","내 질문");
      const head = make("div","turn-meta","나");
      if (data.questionTime) head.append(make("time","turn-time",data.questionTime));
      q.append(head,make("div","question-text",data.question));
      turn.append(q);
    }
    const group = make("div");
    const speaker = make("div","speaker",data.system ? (data.question || "자료 검토") : "공사자료 AI 검토 도우미");
    if (data.answerTime) speaker.append(make("time","turn-time",data.answerTime));
    group.append(speaker);
    const reply = make("div","markdown-body reply");
    reply.innerHTML = md.render(data.body || "");
    decorate(reply, data.refs || {});
    const candidateHeading = Array.from(reply.children).find(node =>
      node.tagName === "H2" && node.textContent === "참고 후보 · 답변에 인용하지 않음");
    if (candidateHeading && candidateHeading.nextElementSibling) {
      const details = make("details", "evidence-candidates");
      details.append(make("summary", "", candidateHeading.textContent));
      candidateHeading.replaceWith(details);
      while (details.nextElementSibling) details.append(details.nextElementSibling);
    }
    group.append(reply);
    turn.append(group);
    thread.append(turn);
    empty.hidden = true;
    if (data.startAtTop === true) window.scrollTo(0,0);
    else if (stick) bottom();
    onScroll();
  }
  function renderHelp(d) {
    const sections = Array.isArray(d.sections) ? d.sections.slice(0, 20) : [];
    const images = d.images || {};
    const manual = make("article", "app-manual markdown-body");
    manual.setAttribute("aria-label", "프로그램 사용 설명서");
    const intro = make("div", "manual-intro");
    intro.innerHTML = md.render(typeof d.intro === "string" ? d.intro : "", {manualImages: images});
    manual.append(intro);
    const nav = make("nav", "manual-index");
    nav.setAttribute("aria-label", "도움말 목차");
    nav.append(make("h2", "", "목차"));
    const list = make("ol", "manual-links");
    const tools = make("div", "manual-controls");
    const openAll = make("button", "", "모두 펼치기"), closeAll = make("button", "", "모두 접기");
    openAll.type = closeAll.type = "button";
    tools.append(openAll, closeAll);
    nav.append(list, tools);
    const group = make("div", "manual-sections");
    sections.forEach((section, i) => {
      if (!section || typeof section.title !== "string") return;
      const chapter = make("details", "manual-chapter");
      chapter.id = "manual-chapter-" + (i + 1);
      if (i === 0) chapter.open = true;
      const summary = make("summary", "", section.title);
      const body = make("div", "manual-chapter-body");
      body.innerHTML = md.render(typeof section.body === "string" ? section.body : "", {manualImages: images});
      chapter.append(summary, body);
      group.append(chapter);
      const jump = make("button", "manual-jump", section.title);
      jump.type = "button";
      jump.addEventListener("click", () => {
        chapter.open = true;
        summary.focus({preventScroll:true});
        chapter.scrollIntoView({block:"start"});
      });
      const item = make("li"); item.append(jump); list.append(item);
    });
    openAll.addEventListener("click", () => group.querySelectorAll("details").forEach(chapter => chapter.open = true));
    closeAll.addEventListener("click", () => group.querySelectorAll("details").forEach(chapter => chapter.open = false));
    if (list.children.length) manual.append(nav, group);
    thread.querySelector(".app-manual")?.remove();
    thread.append(manual);
    document.body.classList.add("help-mode");
    empty.hidden = true;
    window.scrollTo(0, 0);
  }
  function apply(d) {
    if (d?.op === "help" && host && location.hostname === "chat.artcraft.invalid") {
      renderHelp(d);
    } else if (d?.op === "reset") {
      clearActivity();
      thread.querySelectorAll(".turn").forEach(n => n.remove());
      empty.hidden = false;
      window.scrollTo(0,0);
      onScroll();
    } else if (d?.op === "append") {
      append(d);
    } else if (d?.op === "activity" && host && location.hostname === "chat.artcraft.invalid") {
      showActivity(d);
    } else if (d?.op === "activityClear" && host && location.hostname === "chat.artcraft.invalid" &&
               typeof d.id === "string" && /^[0-9a-f]{12}$/.test(d.id)) {
      clearActivity(d.id);
    } else if (d?.op === "pdfEvidence") {
      attachPdfEvidence(d);
    } else if (d?.op === "printReady" && location.hostname === "print.artcraft.invalid") {
      const images = Array.from(thread.querySelectorAll(".pdf-excerpt img"));
      Promise.all([document.fonts.ready, ...images.map(img => img.decode())])
        .then(() => host.postMessage("print-ready"))
        .catch(() => host.postMessage("print-failed"));
    } else if (d?.op === "appearance") {
      const css = document.documentElement.style;
      const family = typeof d.family === "string" && /^[\p{L}\p{N} ._()\-]{1,64}$/u.test(d.family) ? d.family : "";
      const size = Number.isInteger(d.size) && d.size >= 8 && d.size <= 28 ? d.size : 11;
      if (family) css.setProperty("--answer-font", '"' + family + '", "맑은 고딕", "Segoe UI", sans-serif');
      else css.removeProperty("--answer-font");
      css.setProperty("--answer-size", size + "pt");
    }
  }
  host?.addEventListener("message", e => apply(e.data));
  if (exportPayload) {
    try {
      const bytes = Uint8Array.from(atob(exportPayload.textContent.trim()), c => c.charCodeAt(0));
      const events = JSON.parse(new TextDecoder("utf-8", {fatal:true}).decode(bytes));
      for (const d of events) {
        if (d?.op === "append" || d?.op === "appearance" || d?.op === "pdfEvidence") apply(d);
      }
      window.scrollTo(0, 0);
    } catch {
      empty.hidden = false;
      empty.textContent = "대화 기록을 표시하지 못했어요.";
    }
  }
  window.addEventListener("keydown", e => {
    if (!host || !e.ctrlKey || e.shiftKey || e.altKey || e.metaKey || e.isComposing || !e.isTrusted) return;
    const key = e.key.toUpperCase();
    if (key !== "F" && key !== "T" && key !== "Q") return;
    e.preventDefault();
    e.stopPropagation();
    if (!e.repeat) host.postMessage("shortcut:" + key);
  }, true);
  host?.postMessage("ready");
})();