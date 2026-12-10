(() => {
  "use strict";

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const canvas = document.getElementById("media-field");
  const stage = document.getElementById("media-stage");
  const header = document.querySelector("[data-header]");
  const menuToggle = document.querySelector("[data-menu-toggle]");
  const mobileNav = document.querySelector("[data-mobile-nav]");
  const heroPreviewImage = document.getElementById("hero-preview-image");
  const stageViewLabel = document.getElementById("stage-view-label");
  const viewerStatusLabel = document.getElementById("viewer-status-label");
  const viewerCaption = document.getElementById("viewer-caption");
  const toast = document.getElementById("toast");
  const alertBox = document.getElementById("download-alert");
  const alertTitle = document.getElementById("download-alert-title");
  const alertMessage = document.getElementById("download-alert-message");
  const timeline = document.getElementById("version-history");
  const previewButtons = [...document.querySelectorAll("[data-preview-theme]")];
  const viewerImages = [...document.querySelectorAll("[data-preview-image]")];
  const copyButtons = [...document.querySelectorAll("[data-copy-target]")];
  const downloadLinks = [...document.querySelectorAll("[data-download-kind]")];
  const versionLabels = [...document.querySelectorAll("[data-version-label]")];

  let currentVersion = "1.2.0";
  let toastTimer = 0;
  let pointer = { x: -1000, y: -1000, active: false };
  let fieldWidth = 0;
  let fieldHeight = 0;
  let fieldNodes = [];
  let fieldFrame = 0;

  const previewData = {
    glass: {
      src: "screenshots/luna-player-compact.png",
      alt: "Luna Player 无边框玻璃播放控制层",
      label: "GLASS PLAYBACK / BORDERLESS 16:9",
      viewerStatus: "GLASS",
      caption: "GLASS PLAYBACK / BORDERLESS 16:9",
    },
    hdr: {
      src: "screenshots/luna-player-dark.png",
      alt: "Luna Player 播放 HDR10 视频并显示动态范围徽标",
      label: "NATIVE HDR10 / D3D11 OUTPUT",
      viewerStatus: "HDR10",
      caption: "NATIVE HDR10 / D3D11 OUTPUT",
    },
    workspace: {
      src: "screenshots/luna-player-light.png",
      alt: "Luna Player 完整播放工作区",
      label: "WORKSPACE / PLAYBACK + ENHANCEMENT",
      viewerStatus: "WORKSPACE",
      caption: "WORKSPACE / PLAYBACK + ENHANCEMENT",
    },
  };

  const setText = (id, value) => {
    const element = document.getElementById(id);
    if (element) element.textContent = value;
  };

  const showToast = (message) => {
    if (!toast) return;
    window.clearTimeout(toastTimer);
    toast.textContent = message;
    toast.classList.add("visible");
    toastTimer = window.setTimeout(() => toast.classList.remove("visible"), 2400);
  };

  const showAlert = (title, message) => {
    if (!alertBox) return;
    if (alertTitle) alertTitle.textContent = title;
    if (alertMessage) alertMessage.textContent = message;
    alertBox.hidden = false;
  };

  const formatBytes = (bytes) => {
    const value = Number(bytes);
    if (!Number.isFinite(value) || value <= 0) return "大小待确认";
    const gib = value / (1024 ** 3);
    if (gib >= 1) return `${gib.toFixed(2)} GB`;
    return `${(value / (1024 ** 2)).toFixed(1)} MB`;
  };

  const formatDate = (value, longForm = false) => {
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return "发布时间待确认";
    const options = {
      timeZone: "Asia/Shanghai",
      year: "numeric",
      month: longForm ? "long" : "2-digit",
      day: "2-digit",
      ...(longForm ? { hour: "2-digit", minute: "2-digit", hour12: false } : {}),
    };
    return new Intl.DateTimeFormat("zh-CN", options).format(date);
  };

  const formatTimelineDate = (value) => {
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return "日期待确认";
    const parts = new Intl.DateTimeFormat("zh-CN", {
      timeZone: "Asia/Shanghai",
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    }).formatToParts(date);
    const map = Object.fromEntries(parts.map((part) => [part.type, part.value]));
    return `${map.year}.${map.month}.${map.day}`;
  };

  const formatCount = (value) => {
    const number = Number(value);
    return Number.isFinite(number) && number >= 0
      ? new Intl.NumberFormat("zh-CN").format(number)
      : "0";
  };

  const setPreview = (theme, announce = false) => {
    const preview = previewData[theme];
    if (!preview) return;

    previewButtons.forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.previewTheme === theme));
    });

    if (heroPreviewImage) {
      heroPreviewImage.src = preview.src;
      heroPreviewImage.alt = preview.alt;
    }

    viewerImages.forEach((image) => {
      image.classList.toggle("active", image.dataset.previewImage === theme);
    });

    if (stageViewLabel) stageViewLabel.textContent = preview.label;
    if (viewerStatusLabel) viewerStatusLabel.textContent = preview.viewerStatus;
    if (viewerCaption) viewerCaption.textContent = preview.caption;
    if (announce) {
      const label = theme === "glass"
        ? "玻璃播放"
        : theme === "hdr"
          ? "原生 HDR"
          : "完整工作区";
      showToast(`已切换到${label}`);
    }
  };

  previewButtons.forEach((button) => {
    button.addEventListener("click", () => setPreview(button.dataset.previewTheme));
  });

  const resizeField = () => {
    if (!canvas || !canvas.getContext) return;
    const context = canvas.getContext("2d");
    if (!context) return;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    fieldWidth = window.innerWidth;
    fieldHeight = window.innerHeight;
    canvas.width = Math.floor(fieldWidth * ratio);
    canvas.height = Math.floor(fieldHeight * ratio);
    canvas.style.width = `${fieldWidth}px`;
    canvas.style.height = `${fieldHeight}px`;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);

    const count = Math.max(30, Math.min(78, Math.floor(fieldWidth / 24)));
    fieldNodes = Array.from({ length: count }, (_, index) => ({
      x: Math.random() * fieldWidth,
      y: Math.random() * fieldHeight,
      vx: (Math.random() - 0.5) * 0.16,
      vy: (Math.random() - 0.5) * 0.16,
      width: Math.random() * 5 + 1.5,
      height: Math.random() * 8 + 2,
      color: index % 13 === 0 ? "coral" : index % 7 === 0 ? "blue" : "mint",
    }));
  };

  const drawField = () => {
    if (!canvas || !canvas.getContext) return;
    const context = canvas.getContext("2d");
    if (!context) return;
    context.clearRect(0, 0, fieldWidth, fieldHeight);

    fieldNodes.forEach((node, index) => {
      if (!reducedMotion) {
        node.x += node.vx;
        node.y += node.vy;
      }
      if (node.x < -30) node.x = fieldWidth + 30;
      if (node.x > fieldWidth + 30) node.x = -30;
      if (node.y < -30) node.y = fieldHeight + 30;
      if (node.y > fieldHeight + 30) node.y = -30;

      const alpha = node.color === "mint" ? 0.3 : node.color === "coral" ? 0.42 : 0.34;
      context.fillStyle = node.color === "mint"
        ? `rgba(112,246,207,${alpha})`
        : node.color === "coral"
          ? `rgba(255,114,95,${alpha})`
          : `rgba(129,157,255,${alpha})`;
      context.fillRect(node.x, node.y, node.width, node.height);

      for (let otherIndex = index + 1; otherIndex < fieldNodes.length; otherIndex += 1) {
        const other = fieldNodes[otherIndex];
        const distance = Math.hypot(node.x - other.x, node.y - other.y);
        if (distance < 122) {
          context.beginPath();
          context.strokeStyle = `rgba(134,167,177,${(1 - distance / 122) * 0.11})`;
          context.lineWidth = 0.55;
          context.moveTo(node.x, node.y);
          context.lineTo(other.x, other.y);
          context.stroke();
        }
      }

      if (pointer.active) {
        const distance = Math.hypot(node.x - pointer.x, node.y - pointer.y);
        if (distance < 180) {
          context.beginPath();
          context.strokeStyle = `rgba(112,246,207,${(1 - distance / 180) * 0.2})`;
          context.lineWidth = 0.7;
          context.moveTo(node.x, node.y);
          context.lineTo(pointer.x, pointer.y);
          context.stroke();
        }
      }
    });

    if (!reducedMotion) fieldFrame = window.requestAnimationFrame(drawField);
  };

  const updateStageTilt = (event) => {
    if (!stage || reducedMotion) return;
    const x = (event.clientX / window.innerWidth - 0.5) * 2;
    const y = (event.clientY / window.innerHeight - 0.5) * 2;
    stage.style.transform = `rotateX(${-y * 2.4}deg) rotateY(${x * 3.6}deg)`;
  };

  const closeMenu = () => {
    if (!menuToggle || !mobileNav) return;
    mobileNav.classList.remove("open");
    menuToggle.setAttribute("aria-expanded", "false");
    menuToggle.setAttribute("aria-label", "打开导航");
  };

  menuToggle?.addEventListener("click", () => {
    const open = !mobileNav.classList.contains("open");
    mobileNav.classList.toggle("open", open);
    menuToggle.setAttribute("aria-expanded", String(open));
    menuToggle.setAttribute("aria-label", open ? "关闭导航" : "打开导航");
  });

  mobileNav?.querySelectorAll("a").forEach((link) => {
    link.addEventListener("click", closeMenu);
  });

  const onScroll = () => {
    header?.classList.toggle("scrolled", window.scrollY > 20);
  };

  const revealObserver = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (!entry.isIntersecting) return;
        entry.target.classList.add("revealed");
        revealObserver.unobserve(entry.target);
      });
    },
    { threshold: 0.12 },
  );

  document.documentElement.classList.add("reveal-ready");
  document.querySelectorAll("[data-reveal]").forEach((node) => {
    if (reducedMotion) {
      node.classList.add("revealed");
    } else {
      revealObserver.observe(node);
    }
  });

  // Keep the first viewport visible even if an embedded browser delays intersection callbacks.
  window.setTimeout(() => {
    const visibleLimit = window.innerHeight + 96;
    document.querySelectorAll("[data-reveal]:not(.revealed)").forEach((node) => {
      if (node.getBoundingClientRect().top < visibleLimit) node.classList.add("revealed");
    });
  }, 450);

  const applyDownload = (linkId, fileId, url, cacheKey) => {
    if (typeof url !== "string" || !url.trim()) return null;
    const link = document.getElementById(linkId);
    if (!link) return null;

    try {
      const resolved = new URL(url, document.baseURI);
      if (!["http:", "https:"].includes(resolved.protocol)) return null;
      if (cacheKey) resolved.searchParams.set("v", cacheKey);
      const fileName = decodeURIComponent(resolved.pathname.split("/").pop() || "");
      const dotIndex = fileName.lastIndexOf(".");
      const downloadName = cacheKey && dotIndex > 0
        ? `${fileName.slice(0, dotIndex)}-${cacheKey}${fileName.slice(dotIndex)}`
        : fileName;
      link.href = resolved.href;
      if (fileName) {
        link.setAttribute("download", downloadName);
        if (fileId) setText(fileId, downloadName);
      }
      return resolved.href;
    } catch {
      return null;
    }
  };

  const refreshStats = async () => {
    try {
      const response = await fetch("/api/v1/stats", { cache: "no-store" });
      if (!response.ok) throw new Error(`stats: ${response.status}`);
      const stats = await response.json();
      const downloads = stats.downloads || {};
      setText("installer-downloads", `${formatCount(downloads.installer)} 次`);
      setText("single-downloads", `${formatCount(downloads.single)} 次`);
      setText("archive-downloads", `${formatCount(downloads.portable)} 次`);
    } catch {
      setText("installer-downloads", "统计暂不可用");
      setText("single-downloads", "统计暂不可用");
      setText("archive-downloads", "统计暂不可用");
    }
  };

  const trackDownload = (event) => {
    const kind = event.currentTarget.dataset.downloadKind;
    if (!kind) return;
    const endpoint = `/api/v1/download/${kind}`;
    const payload = new Blob(["download"], { type: "text/plain" });
    if (navigator.sendBeacon) {
      if (navigator.sendBeacon(endpoint, payload)) {
        window.setTimeout(refreshStats, 900);
        return;
      }
    }
    void fetch(endpoint, {
      method: "POST",
      body: payload,
      keepalive: true,
    }).then(() => window.setTimeout(refreshStats, 900)).catch(() => {});
  };

  downloadLinks.forEach((link) => link.addEventListener("click", trackDownload));

  const updateVersionLabels = (version) => {
    currentVersion = version || currentVersion;
    versionLabels.forEach((label) => {
      label.textContent = currentVersion;
    });
    setText("setup-version-label", `v${currentVersion}`);
  };

  const loadLatestRelease = async () => {
    try {
      const response = await fetch("latest.json", { cache: "no-store" });
      if (!response.ok) throw new Error(`latest.json: ${response.status}`);
      const data = await response.json();
      const version = data.version ? `v${data.version}` : "版本待确认";
      updateVersionLabels(data.version);

      applyDownload("hero-installer-link", null, data.installerDownloadUrl, data.version);
      applyDownload("installer-link", "installer-file", data.installerDownloadUrl, data.version);
      applyDownload("single-link", "single-file", data.singleDownloadUrl, data.version);
      applyDownload("archive-link", "archive-file", data.downloadUrl, data.version);

      setText("hero-version", `最新版本 ${version}`);
      setText("hero-installer-size", `Windows x64 · ${formatBytes(data.installerSize)}`);
      setText("hero-published", formatDate(data.publishedAt));
      setText("installer-size", formatBytes(data.installerSize));
      setText("single-size", formatBytes(data.singleSize));
      setText("archive-size", formatBytes(data.archiveSize));
      setText("installer-sha", data.installerSha256 || "未提供");
      setText("single-sha", data.singleSha256 || "未提供");
      setText("archive-sha", data.sha256 || "未提供");
      setText("release-version", version);
      setText("release-panel-title", version);
      setText("notes", data.notes || "暂无更新说明");
      setText("release-date", formatDate(data.publishedAt, true));
      document.title = `Luna Player（LunaPlayer）${version} - Windows 视频播放器下载`;
    } catch {
      setText("hero-version", "版本信息读取失败");
      setText("hero-published", "仍可使用固定下载入口");
      setText("notes", "暂时无法读取线上更新信息。如果下载未开始，请检查网络后刷新页面。");
      showAlert(
        "版本信息读取失败。",
        "页面仍保留固定的安装版、单文件版和便携包入口。如果下载没有开始，请检查网络后重试。",
      );
    }
  };

  const renderVersionHistory = (versions) => {
    if (!timeline || !Array.isArray(versions) || !versions.length) return;
    timeline.replaceChildren();

    versions.slice(0, 6).forEach((release, index) => {
      const article = document.createElement("article");
      article.className = "timeline-item";

      const meta = document.createElement("div");
      meta.className = "timeline-meta";
      const version = document.createElement("strong");
      version.textContent = `v${release.version}`;
      const date = document.createElement("time");
      date.className = "timeline-date";
      date.dateTime = release.publishedAt || "";
      date.textContent = formatTimelineDate(release.publishedAt);
      meta.append(version, date);

      if (index === 0 || release.version === currentVersion) {
        const current = document.createElement("span");
        current.className = "timeline-current";
        current.textContent = "CURRENT";
        meta.append(current);
      }

      const body = document.createElement("div");
      body.className = "timeline-body";
      const title = document.createElement("h3");
      title.textContent = release.title || `Luna Player ${release.version}`;
      const list = document.createElement("ul");
      const changes = Array.isArray(release.changes) && release.changes.length
        ? release.changes
        : [release.notes || "版本更新说明待补充。"];
      changes.slice(0, 5).forEach((change) => {
        const item = document.createElement("li");
        item.textContent = change;
        list.append(item);
      });
      body.append(title, list);
      article.append(meta, body);
      timeline.append(article);
    });
  };

  const loadVersionHistory = async () => {
    try {
      const response = await fetch("version-history.json", { cache: "no-store" });
      if (!response.ok) throw new Error(`version-history.json: ${response.status}`);
      const data = await response.json();
      renderVersionHistory(data.versions);
    } catch {
      // The static current release entry remains available when the history file cannot load.
    }
  };

  const copyText = async (text) => {
    if (!text || text === "正在读取..." || text === "未提供") {
      showToast("校验值尚未读取完成");
      return;
    }
    try {
      await navigator.clipboard.writeText(text);
      showToast("SHA-256 已复制");
    } catch {
      const helper = document.createElement("textarea");
      helper.value = text;
      helper.setAttribute("readonly", "");
      helper.style.position = "fixed";
      helper.style.opacity = "0";
      document.body.append(helper);
      helper.select();
      const copied = document.execCommand("copy");
      helper.remove();
      showToast(copied ? "SHA-256 已复制" : "复制失败，请手动选择校验值");
    }
  };

  copyButtons.forEach((button) => {
    button.addEventListener("click", () => {
      const target = document.getElementById(button.dataset.copyTarget);
      void copyText(target?.textContent.trim() || "");
    });
  });

  window.addEventListener("resize", () => {
    resizeField();
    if (window.innerWidth > 960) closeMenu();
  });

  window.addEventListener("scroll", onScroll, { passive: true });
  window.addEventListener("pointermove", (event) => {
    pointer = { x: event.clientX, y: event.clientY, active: true };
    updateStageTilt(event);
  }, { passive: true });
  window.addEventListener("pointerleave", () => {
    pointer.active = false;
    if (stage) stage.style.transform = "";
  });
  window.addEventListener("keydown", (event) => {
    if (event.key === "Escape") closeMenu();
  });
  window.addEventListener("offline", () => {
    showAlert("当前处于离线状态。", "版本信息与下载可能无法加载，请恢复网络后刷新页面。");
  });

  Object.values(previewData).forEach((preview) => {
    const image = new Image();
    image.src = preview.src;
  });

  resizeField();
  drawField();
  onScroll();
  void refreshStats();
  window.setInterval(refreshStats, 30_000);
  void loadLatestRelease();
  void loadVersionHistory();
})();
