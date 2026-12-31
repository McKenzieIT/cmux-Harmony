/*
 * cmux Harmony web client: screens, connection and input. Protocol and terminal
 * logic live in proto.js (unit-tested); this file only wires them to the DOM.
 */
(function () {
  'use strict';

  const P = window.CmxProto;

  const LS = {
    token: 'cmuxHarmony.token',
    name: 'cmuxHarmony.name',
    fit: 'cmuxHarmony.fit',
    font: 'cmuxHarmony.fontSize',
    phone: 'cmuxHarmony.phoneWidth',
    readOnly: 'cmuxHarmony.readOnly',
    collapsed: 'cmuxHarmony.collapsedGroups',
    altNotice: 'cmuxHarmony.altNoticeDismissed',
    keyLayout: 'cmuxHarmony.keyLayout'
  };
  const WS_IDLE_MS = 10000;
  const FEED_POLL_MS = 1500;
  /** The whole feed timeline is bigger than the pending list, so it is refetched less often, and only while shown. */
  const TIMELINE_POLL_MS = 5000;
  const RECONNECT_MIN_MS = 1000;
  const RECONNECT_MAX_MS = 15000;
  const REQUEST_TIMEOUT_MS = 20000;
  const TOAST_MS = 2500;
  const FALLBACK_BG = '#1E1E1E';
  const FALLBACK_FG = '#D4D4D4';
  const FONT_FAMILY = 'ui-monospace, Menlo, Consolas, "Courier New", monospace';
  const MIN_FONT = 8;
  const MAX_FONT = 30;
  const CAP_SCREEN_ANCHOR = 'terminal.render_grid.screen_anchor.v1';
  const CAP_SHARED_SIZING = 'terminal.shared_sizing.v1';
  const MINUTE = 60;
  const HOUR = 60 * MINUTE;
  const DAY = 24 * HOUR;

  /** The key bar's sticky modifiers (⌃ ⌥ ⌘ ⇧), as in the native app and the official client. */
  const modifiers = new P.ModifierState();

  /** The bar's keys in the user's order, shown or hidden; an empty list is the default bar. */
  function loadKeyLayout() {
    try {
      const raw = lsGet(LS.keyLayout);
      if (raw !== null) {
        return P.resolveKeyLayout(JSON.parse(raw));
      }
    } catch (e) {
      // An unreadable layout falls back to the default bar.
    }
    return P.defaultKeyLayout();
  }

  function saveKeyLayout(layout) {
    lsSet(LS.keyLayout, JSON.stringify(layout));
  }

  const TEXT = {
    connecting: '连接中…',
    connected: '已连接',
    disconnected: '未连接，正在重试',
    offline: '未连接',
    upstreamDown: '已连上网关，但 Mac 上的 cmux 没有响应。请确认 cmux 正在运行。',
    refused: 'cmux 拒绝了网关。请打开 cmux 设置 → Automation，把 Socket control mode 改为 Automation mode。',
    noTerminal: '这个工作区没有终端',
    noSurface: '这个工作区没有可显示的终端',
    waiting: '等待连接…',
    loading: '正在加载终端…',
    notReady: '这个终端还没有画面（尚未就绪），正在等待…',
    roBadge: '只读',
    rwBadge: '可操作',
    roOn: '已切换为只读：不会改变 Mac 上的任何东西',
    roOff: '已切换为可操作：打开工作区会在 Mac 上选中它，可以发送输入',
    invalidToken: '令牌至少需要 16 个字符',
    unpair: '取消配对？将清除保存的令牌并断开连接。',
    pinned: '置顶',
    newWorkspace: '新建工作区',
    pin: '置顶',
    unpin: '取消置顶',
    rename: '重命名',
    close: '关闭工作区',
    ok: '确定',
    create: '创建',
    nameHint: '工作区名称',
    nameRequired: '名称不能为空',
    closeConfirm: '关闭后这个工作区及其终端会在 Mac 上结束。',
    disconnected: '未连接',
    openTerminal: '查看终端',
    expand: '展开',
    collapse: '收起',
    collapseGroup: '收起分组',
    expandGroup: '展开分组',
    submit: '提交',
    customAnswer: '其他（自己填写）',
    justNow: '刚刚',
    minutesAgo: '分钟前',
    hoursAgo: '小时前',
    daysAgo: '天前',
    inactive: '不活跃',
    terminalUntitled: '终端',
    textLoading: '正在读取…',
    copied: '已复制',
    copyFailed: '复制失败',
    macSurfaces: 'Mac 表面',
    surfaceKinds: {
      browser: '浏览器', extensionBrowser: '浏览器', markdown: 'Markdown', filePreview: '文件预览',
      todo: '待办清单', agentSession: 'agent 会话'
    },
    surfaceOther: 'Mac 表面',
    surfaceHint: '这是 Mac 上的%s，手机上看不到它的内容',
    openOnMac: '在 Mac 上打开',
    backToTerminal: '返回终端',
    openedOnMac: '已在 Mac 上打开',
    todoAddEmpty: '先写点内容再添加',
    todoDelete: '删除',
    todoStatusAuto: '自动',
    todoStatusLanes: { todo: '待办', working: '进行中', 'needs-attention': '需要注意', review: '待审查', done: '完成' },
    todoStates: { pending: '○', in_progress: '◐', completed: '●' },
    todoProgress: '%d/%d',
    notifMarkAllTitle: '全部标为已读？',
    notifMarkAllMessage: '把 Mac 上所有通知都标为已读。',
    notifMarkAll: '全部已读',
    notifMarkRead: '标为已读',
    more: '更多',
    revisePlaceholder: '修改意见（退回给 agent 的原因）',
    reviseSubmit: '退回修改',
    fontHud: '字号 %d',
    fontReset: '恢复默认',
    wsLoading: '正在加载…',
    notifDismiss: '忽略',
    notifToday: '今天',
    notifYesterday: '昨天',
    notifOpenFailed: '这个通知的工作区已不在列表里',
    todoFailed: '待办没有改成，Mac 那边拒绝了这次修改',
    pasteKey: '粘贴',
    clipEmpty: '剪贴板没有文本',
    historyLoading: '正在加载历史…',
    historyEnd: '没有更早的历史了',
    backToBottom: '回到底部',
    keysSettings: '键位设置',
    keysTitle: '键位栏',
    keysHint: '打开的键显示在终端上方的键位栏里；用箭头调整顺序。',
    keysReset: '恢复默认',
    searchEmpty: '没有匹配的工作区',
    unreadEmpty: '没有未读的工作区',
    showAll: '显示全部',
    groupPin: '置顶分组',
    groupUnpin: '取消置顶分组',
    groupRename: '重命名分组',
    groupNew: '新建分组',
    groupNameHint: '分组名称（这个工作区会成为分组头）',
    groupNewWs: '在分组中新建工作区',
    groupUngroup: '解散分组（保留工作区）',
    groupDelete: '删除分组（关闭工作区）',
    groupUngroupTitle: '解散分组？',
    groupUngroupMessage: '会在 Mac 上解散这个分组，保留其中的工作区。',
    groupDeleteTitle: '删除分组？',
    groupDeleteMessage: '会在 Mac 上删除这个分组并关闭其中的工作区。',
    groupAnchor: '分组头的工作区：%s',
    setAnchor: '设为分组头',
    removeFromGroup: '从分组移出',
    moveToGroup: '移到分组…',
    markRead: '标为已读',
    markUnread: '标为未读',
    feedTimelineEmpty: '还没有请求',
    feedLoading: '正在加载…',
    conclusions: {
      expired: '已过期', once: '已允许一次', always: '始终允许', all: '全部允许', bypass: '已跳过权限',
      denied: '已拒绝', revised: '已退回修改', approved: '已批准', answered: '已回答'
    },
    keyNames: {
      control: 'Control', alternate: 'Option（Alt）', command: 'Command', shift: 'Shift', paste: '粘贴',
      tab: 'Tab', escape: 'Esc', return: '回车', ctrlC: 'Ctrl-C（中断）', ctrlD: 'Ctrl-D（结束输入）',
      ctrlL: '清屏（Ctrl-L）', up: '上', down: '下', left: '左', right: '右', home: 'Home', end: 'End',
      pageUp: 'PgUp', pageDown: 'PgDn', ctrlZ: 'Ctrl-Z（挂起）', tilde: '波浪号 ~', pipe: '竖线 |',
      dollar: '美元符 $', slash: '斜杠 /', at: '艾特 @', del: 'Delete'
    },
    kinds: { permissionRequest: '权限请求', question: '提问', exitPlan: '退出计划模式' },
    modes: {
      once: '允许一次', always: '始终允许', all: '全部允许', deny: '拒绝',
      ultraplan: 'Ultra plan', bypassPermissions: '跳过权限', autoAccept: '自动接受', manual: '手动确认'
    }
  };

  // ---------------------------------------------------------------- helpers

  const $ = function (id) {
    return document.getElementById(id);
  };

  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) {
      node.className = cls;
    }
    if (text !== undefined) {
      node.textContent = text;
    }
    return node;
  }

  function lsGet(key) {
    try {
      return localStorage.getItem(key);
    } catch (e) {
      return null;
    }
  }

  function lsSet(key, value) {
    try {
      localStorage.setItem(key, value);
    } catch (e) {
      // Private mode or a full quota: pairing simply will not persist.
    }
  }

  function relativeTime(epochSeconds) {
    if (!(epochSeconds > 0)) {
      return TEXT.inactive;
    }
    const diff = Math.max(0, Math.floor(Date.now() / 1000) - epochSeconds);
    if (diff < MINUTE) {
      return TEXT.justNow;
    }
    if (diff < HOUR) {
      return Math.floor(diff / MINUTE) + ' ' + TEXT.minutesAgo;
    }
    if (diff < DAY) {
      return Math.floor(diff / HOUR) + ' ' + TEXT.hoursAgo;
    }
    return Math.floor(diff / DAY) + ' ' + TEXT.daysAgo;
  }

  function truncate(text, max) {
    return text.length <= max ? text : text.substring(0, max - 1) + '…';
  }

  let toastTimer = -1;

  function toast(message) {
    const node = $('toast');
    node.textContent = message;
    node.classList.remove('hidden');
    if (toastTimer !== -1) {
      clearTimeout(toastTimer);
    }
    toastTimer = setTimeout(() => {
      node.classList.add('hidden');
      toastTimer = -1;
    }, TOAST_MS);
  }

  /** The groups this browser keeps collapsed (group id -> collapsed), kept in localStorage. */
  function loadCollapsed() {
    const out = new Map();
    const raw = lsGet(LS.collapsed);
    if (raw) {
      try {
        const rec = P.asObject(JSON.parse(raw));
        if (rec !== null) {
          for (const id of Object.keys(rec)) {
            out.set(id, rec[id] === true);
          }
        }
      } catch (e) {
        // A damaged table only means the Mac's states seed it again.
      }
    }
    return out;
  }

  // ---------------------------------------------------------------- state

  const state = {
    token: lsGet(LS.token) || '',
    name: lsGet(LS.name) || '',
    connState: 'disconnected',
    upstream: { rpcConnected: false, eventsConnected: false, refused: false, hint: '', hostStatus: null },
    host: null,
    // In the Mac's order (mobile.workspace.list), pinned rows already in front; never reordered here.
    workspaces: [],
    groups: [],
    // The list as it is shown: group headers and rows, projected from workspaces and groups;
    // a flat run of matching rows (pinned first) while a search or the unread filter narrows it.
    sections: [],
    query: '',
    unreadOnly: false,
    // Which groups this browser keeps collapsed. Local state: the Mac's is_collapsed
    // seeds a group the first time it is seen, then this decides, and nothing goes back.
    collapsed: loadCollapsed(),
    feed: [],
    // The approvals page as a timeline (like the official app's feed): every
    // actionable row, settled ones included with what they were decided. Only
    // fetched while the page shows it; feed stays the pending rows for the badge.
    timeline: [],
    timelineLoaded: false,
    feedUnavailable: false,
    pendingOnly: false,
    // Mac 侧栏的通知：notification.list 的行。页面开着时 1.5 s 轮询，其余
    // 时间 5 s 轮询一次只为角标。
    notifications: [],
    notificationsLoaded: false,
    notifUnreadOnly: false,
    /** False until the first workspace list answer arrived: loading and empty look different. */
    workspacesLoaded: false,
    screen: 'pair',
    opened: { workspaceId: '', surfaceId: '', title: '', macSurfaceId: '' },
    fitWidth: lsGet(LS.fit) !== '0',
    fontSize: parseInt(lsGet(LS.font) || '13', 10) || 13,
    // "按手机宽度显示": ask cmux to lay the terminal out at this screen's size.
    phoneWidth: lsGet(LS.phone) === '1',
    // A read-only pairing only watches: nothing is sent that could change the Mac.
    readOnly: lsGet(LS.readOnly) === '1',
    // "Don't show again" for the full-screen-app notice, as the official app keeps it.
    altNoticeDismissed: lsGet(LS.altNotice) === '1',
    keyLayout: loadKeyLayout(),
    clientId: P.clientId({ getItem: lsGet, setItem: lsSet }),
    /** feed item id -> one draft per question: { optionIds, customText }, like the native card */
    drafts: new Map(),
    expanded: new Set(), // feed item ids whose tool input is shown in full
    feedOverflow: new Set(), // feed item ids whose stronger-mode row is revealed
    refreshedAt: 0 // when the last full refresh started; see conn.onUpstream
  };

  function ready() {
    return state.connState === 'connected' && state.upstream.rpcConnected;
  }

  function screenAnchor() {
    const host = state.host;
    return host !== null && host.capabilities.indexOf(CAP_SCREEN_ANCHOR) >= 0;
  }

  // Workspace actions, gated the same way the official iOS client gates them
  // (MobileWorkspaceActionCapabilities): pin/unpin need workspace.actions.v1,
  // rename also needs workspace.metadata.v1, close needs workspace.close.v1.
  function hostCapabilities() {
    const host = state.host;
    return host !== null && Array.isArray(host.capabilities) ? host.capabilities : [];
  }

  function canWorkspaceAction() {
    return hostCapabilities().indexOf('workspace.actions.v1') >= 0;
  }

  function canRenameWorkspace() {
    return canWorkspaceAction() && hostCapabilities().indexOf('workspace.metadata.v1') >= 0;
  }

  function canCloseWorkspace() {
    return hostCapabilities().indexOf('workspace.close.v1') >= 0;
  }

  /** "Open on Mac" needs the surface.focus.v1 capability, and changes the Mac: never for a read-only pairing. */
  function canFocusSurface() {
    return !state.readOnly && hostCapabilities().indexOf('surface.focus.v1') >= 0;
  }

  function canManageWorkspaces() {
    return !state.readOnly && (canWorkspaceAction() || canCloseWorkspace());
  }

  /** Groups can be managed on the Mac (workspace.groups.v1): the official app's "supportsGroupActions". */
  function canGroupActions() {
    return !state.readOnly && hostCapabilities().indexOf('workspace.groups.v1') >= 0;
  }

  /** The group a row belongs to, by the projection's rule. */
  function groupOf(ws) {
    return P.groupOfWorkspace(ws, state.groups);
  }

  /** Whether a row is the anchor its group's header stands for; those cannot move. */
  function isAnchor(ws) {
    return state.groups.some((g) => !g.isEmpty && g.anchorWorkspaceId === ws.id);
  }

  /**
   * The groups a workspace could move to, in the Mac's order: every group on
   * the Mac except its own — empty ones too, or the phone could never give a
   * group its first member (MobileWorkspaceGroupMoveMenu filters by Mac only).
   */
  function moveTargets(ws) {
    return state.groups.filter((g) => g.id !== '' && g.id !== ws.groupId && g.anchorWorkspaceId !== ws.id);
  }

  /**
   * Switches the current pairing between watching and acting. The request
   * path enforces it from the next request on; the choice is kept. quiet
   * suppresses the toast (pairing and unpairing announce nothing).
   */
  function setReadOnly(readOnly, quiet) {
    readOnly = !!readOnly;
    if (state.readOnly === readOnly) {
      return;
    }
    state.readOnly = readOnly;
    lsSet(LS.readOnly, readOnly ? '1' : '0');
    if (readOnly) {
      // Phone-width mode reports a viewport, which re-lays the terminal out on the Mac.
      setPhoneWidth(false);
      state.drafts.clear();
    }
    renderHeader();
    renderScreen();
    if (!quiet) {
      toast(readOnly ? TEXT.roOn : TEXT.roOff);
    }
  }

  function currentWorkspace() {
    return state.workspaces.find((ws) => ws.id === state.opened.workspaceId) || null;
  }

  /** The list as it is shown: grouped, or flat while a search or filter narrows it. */
  function rebuildSections() {
    const filter = { query: state.query, unreadOnly: state.unreadOnly };
    state.sections = P.filterIsActive(filter)
      ? P.filterWorkspaceSections(state.workspaces, state.groups, filter)
      : P.projectWorkspaceSections(state.workspaces, state.groups, state.collapsed);
  }

  function filterActive() {
    return P.filterIsActive({ query: state.query, unreadOnly: state.unreadOnly });
  }

  function saveCollapsed() {
    const rec = {};
    state.collapsed.forEach((value, key) => {
      rec[key] = value;
    });
    lsSet(LS.collapsed, JSON.stringify(rec));
  }

  /** The first time a group is seen, the Mac's collapse state is what this browser starts with. */
  function seedCollapsed(groups) {
    let fresh = false;
    for (const g of groups) {
      if (g.id !== '' && !g.isEmpty && !state.collapsed.has(g.id)) {
        state.collapsed.set(g.id, g.isCollapsed);
        fresh = true;
      }
    }
    if (fresh) {
      saveCollapsed();
    }
  }

  /** Collapses or expands a group on this browser only; nothing is sent to the Mac, so a read-only pairing may do it too. */
  function toggleGroup(groupId) {
    if (groupId === '') {
      return;
    }
    state.collapsed.set(groupId, !(state.collapsed.get(groupId) === true));
    saveCollapsed();
    rebuildSections();
    if (state.screen === 'list') {
      renderWorkspaces();
    }
  }

  // ---------------------------------------------------------------- connection
  // One WebSocket to the gateway. Requests are JSON frames multiplexed by
  // numeric id; events and gateway notifications arrive as frames with "type".

  const conn = {
    ws: null,
    nextId: 1,
    pending: new Map(),
    state: 'disconnected',
    detail: '',
    wantConnected: false,
    reconnectTimer: -1,
    reconnectDelay: RECONNECT_MIN_MS,
    // Bumped on every open/close so callbacks from an old socket are ignored.
    session: 0,
    lastError: '',
    onState: null,
    onUpstream: null,
    onEvent: null,

    connect() {
      this.wantConnected = true;
      clearTimeout(this.reconnectTimer);
      if (this.state !== 'disconnected') {
        return;
      }
      this.open();
    },

    disconnect() {
      this.wantConnected = false;
      clearTimeout(this.reconnectTimer);
      this.session++;
      if (this.ws !== null) {
        const ws = this.ws;
        this.ws = null;
        try {
          ws.close();
        } catch (e) {
          // already closed
        }
      }
      this.failAll('gateway_upstream_down', 'disconnected');
      this.setState('disconnected', '');
    },

    open() {
      this.session++;
      const session = this.session;
      this.setState('connecting', '');
      const scheme = location.protocol === 'https:' ? 'wss:' : 'ws:';
      let ws;
      try {
        // Browsers cannot set headers on a WebSocket handshake.
        ws = new WebSocket(scheme + '//' + location.host + '/ws?token=' + encodeURIComponent(state.token));
      } catch (e) {
        this.scheduleReconnect();
        return;
      }
      this.ws = ws;
      ws.onopen = () => {
        if (session !== this.session) {
          return;
        }
        this.reconnectDelay = RECONNECT_MIN_MS;
        this.setState('connected', '');
      };
      ws.onmessage = (ev) => {
        if (session !== this.session) {
          return;
        }
        handleFrame(String(ev.data));
      };
      ws.onclose = (ev) => {
        if (session !== this.session) {
          return;
        }
        this.handleClosed('closed (' + ev.code + ')');
      };
      ws.onerror = () => {
        if (session !== this.session) {
          return;
        }
        this.lastError = 'websocket error';
      };
    },

    handleClosed(reason) {
      this.ws = null;
      if (this.state === 'disconnected') {
        return;
      }
      this.failAll('gateway_upstream_down', 'connection to the gateway lost');
      this.setState('disconnected', reason || this.lastError);
      if (this.wantConnected) {
        this.scheduleReconnect();
      }
    },

    scheduleReconnect() {
      clearTimeout(this.reconnectTimer);
      const delay = this.reconnectDelay;
      this.reconnectDelay = Math.min(RECONNECT_MAX_MS, this.reconnectDelay * 2);
      this.reconnectTimer = setTimeout(() => {
        this.reconnectTimer = -1;
        if (this.wantConnected) {
          this.open();
        }
      }, delay);
    },

    setState(st, detail) {
      this.state = st;
      this.detail = detail;
      if (this.onState !== null) {
        this.onState(st);
      }
    },

    failAll(code, message) {
      if (this.pending.size === 0) {
        return;
      }
      const calls = Array.from(this.pending.values());
      this.pending.clear();
      for (const call of calls) {
        clearTimeout(call.timer);
        call.resolve({ ok: false, result: null, error: { code: code, message: message } });
      }
    },

    request(method, params) {
      return new Promise((resolve) => {
        if (state.readOnly && !P.isReadOnlyMethod(method, params)) {
          // Refused before it leaves the phone: a read-only pairing changes nothing on the Mac.
          resolve({ ok: false, result: null, error: { code: 'read_only', message: method + ' is not sent: this pairing is read-only' } });
          return;
        }
        const ws = this.ws;
        if (ws === null || this.state !== 'connected') {
          resolve({ ok: false, result: null, error: { code: 'gateway_upstream_down', message: 'not connected to the gateway' } });
          return;
        }
        const id = this.nextId++;
        const call = { resolve: resolve, method: method, timer: -1 };
        call.timer = setTimeout(() => {
          if (this.pending.has(id)) {
            this.pending.delete(id);
            resolve({ ok: false, result: null, error: { code: 'gateway_timeout', message: method + ' timed out' } });
          }
        }, REQUEST_TIMEOUT_MS);
        this.pending.set(id, call);
        try {
          ws.send(JSON.stringify({ id: id, method: method, params: params === undefined ? null : params }));
        } catch (e) {
          const pending = this.pending.get(id);
          if (pending !== undefined) {
            this.pending.delete(id);
            clearTimeout(pending.timer);
            pending.resolve({ ok: false, result: null, error: { code: 'gateway_send_failed', message: String(e) } });
          }
        }
      });
    }
  };

  function handleFrame(text) {
    if (text.length === 0) {
      return;
    }
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch (e) {
      return;
    }
    const rec = P.asObject(parsed);
    if (rec === null) {
      return;
    }
    if (typeof rec.type === 'string') {
      if (rec.type === 'gateway') {
        const g = P.decodeGateway(rec);
        if (g !== null && conn.onUpstream !== null) {
          conn.onUpstream(g.upstream);
        }
      } else if (rec.type === 'event') {
        const ev = P.decodeEvent(rec);
        if (ev !== null && conn.onEvent !== null) {
          conn.onEvent(ev);
        }
      }
      return;
    }
    if (typeof rec.id !== 'number') {
      return;
    }
    const call = conn.pending.get(rec.id);
    if (call === undefined) {
      return;
    }
    conn.pending.delete(rec.id);
    clearTimeout(call.timer);
    if (rec.ok === true) {
      const result = rec.result === undefined ? null : rec.result;
      call.resolve({ ok: true, result: result, error: null });
    } else {
      const err = P.asObject(rec.error) || {};
      call.resolve({
        ok: false,
        result: null,
        error: { code: typeof err.code === 'string' ? err.code : 'unknown', message: typeof err.message === 'string' ? err.message : '' }
      });
    }
  }

  // ---------------------------------------------------------------- pollers
  // cmux's local socket pushes neither terminal content nor new feed items,
  // so everything is polled; events from the stream only trigger earlier polls.

  const workspacePoller = new P.PeriodicPoller(async () => {
    await refreshWorkspaces();
    return WS_IDLE_MS;
  });
  const feedPoller = new P.PeriodicPoller(async () => {
    await refreshFeed();
    return FEED_POLL_MS;
  });
  const timelinePoller = new P.PeriodicPoller(async () => {
    await refreshTimeline();
    return TIMELINE_POLL_MS;
  });
  // The notifications page polls like the feed; the badge keeps its own slow
  // poll so the header shows the unread count everywhere else.
  const notificationPoller = new P.PeriodicPoller(async () => {
    await refreshNotifications();
    return FEED_POLL_MS;
  });
  const notifBadgePoller = new P.PeriodicPoller(async () => {
    await refreshNotifications();
    return 5000;
  });

  const term = {
    model: new P.GridModel(),
    poller: null,
    unchanged: 0,
    cellW: 8,
    cellH: 17,
    loading: true,
    status: '',
    /** The latest frame was the alternate screen: a full-screen app is running (Claude Code, codex…). */
    onAltScreen: false,
    // Looking back through the history: the frozen picture of the rows above
    // the screen and the screen itself, fetched with max_scrollback_rows. While
    // it is shown the live polls are held, so the text under the finger does not
    // move; it is let go when the user is back at the bottom. Never on the
    // alternate screen, which has no scrollback.
    history: new P.ScrollbackModel(),
    historyRows: 0,
    historyLoading: false,
    inHistory: false,
    /** Whether the picture's end (the live screen's last row) is in view; the way back shows when it is not. */
    historyAtEnd: true,
    /** Scroll events right after the picture changed are the view settling, not the user: ignored until then. */
    historySettleUntil: 0,
    lastScrollTop: -1,
    historyEndShown: false
  };
  term.poller = new P.PeriodicPoller(pollTerminal);

  async function refreshAll() {
    state.refreshedAt = Date.now();
    await refreshWorkspaces();
    await refreshFeed();
    if (state.screen === 'feed') {
      await refreshTimeline();
    }
  }

  async function refreshWorkspaces() {
    if (!ready()) {
      return;
    }
    const res = await conn.request('mobile.workspace.list', null);
    if (res.ok) {
      const list = P.decodeWorkspaceList(res.result);
      state.workspaces = list.workspaces;
      state.groups = list.groups;
      state.workspacesLoaded = true;
      seedCollapsed(list.groups);
      rebuildSections();
      if (list.hostStatus !== null) {
        state.host = list.hostStatus;
      }
      renderScreen();
    }
  }

  async function refreshFeed() {
    if (!ready()) {
      return;
    }
    const res = await conn.request('feed.list', { pending_only: true });
    if (res.ok) {
      state.feed = P.decodeFeedList(res.result);
      renderHeader();
      if (state.screen === 'feed') {
        renderFeed();
      }
    } else if (res.error && res.error.code === 'method_not_found') {
      state.feed = [];
    }
  }

  /** The whole timeline; only while the approvals page shows it. */
  async function refreshTimeline() {
    if (!ready()) {
      return;
    }
    const res = await conn.request('feed.list', { pending_only: false });
    if (res.ok) {
      state.timeline = P.decodeFeedList(res.result);
      state.timelineLoaded = true;
      state.feedUnavailable = false;
    } else if (res.error && res.error.code === 'method_not_found') {
      // A cmux that predates the feed: the page says so instead of showing an empty timeline.
      state.feedUnavailable = true;
      state.timelineLoaded = true;
    }
    if (state.screen === 'feed') {
      renderFeed();
    }
  }

  /** The approvals page came on screen (or left): keep the timeline fresh from now on, or stop. */
  function showTimeline(wanted) {
    if (wanted) {
      timelinePoller.start(TIMELINE_POLL_MS);
      timelinePoller.kick();
    } else {
      timelinePoller.stop();
    }
  }

  async function refreshNotifications() {
    if (!ready()) {
      return;
    }
    const res = await conn.request('notification.list', {});
    if (res.ok) {
      state.notifications = P.decodeNotificationList(res.result);
      state.notificationsLoaded = true;
      if (state.screen === 'notifications') {
        renderNotifications();
      }
    }
    renderHeader();
  }

  /** The notifications page came on screen (or left): swap the fast page poll for the slow badge poll. */
  function showNotifications(wanted) {
    if (wanted) {
      notifBadgePoller.stop();
      notificationPoller.start(FEED_POLL_MS);
      notificationPoller.kick();
    } else {
      notificationPoller.stop();
      if (state.connState === 'connected') {
        notifBadgePoller.start(5000);
        notifBadgePoller.kick();
      }
    }
  }

  async function pollTerminal() {
    if (state.opened.macSurfaceId !== '') {
      // A Mac surface is on screen instead of the terminal: nothing to fetch.
      // When it is gone from the list, the terminal comes back on its own.
      if (currentMacSurface() === null) {
        state.opened.macSurfaceId = '';
        renderScreen();
      } else {
        return 1000;
      }
    }
    const surfaceId = state.opened.surfaceId;
    if (!surfaceId) {
      term.status = TEXT.noSurface;
      term.loading = false;
      renderTerminalOverlay();
      return 1000;
    }
    if (!ready()) {
      term.status = TEXT.waiting;
      term.loading = false;
      renderTerminalOverlay();
      return 1000;
    }
    if (!term.history.isEmpty) {
      if (!term.loading) {
        // Looking back through the history: the live polls wait, so the frozen
        // picture stays still under the finger. A pending re-layout (font size,
        // fit mode) drops the picture instead and fetches afresh below.
        return 1000;
      }
      clearHistory();
    }
    const started = Date.now();
    const params = {
      surface_id: surfaceId,
      anchor: screenAnchor() ? 'screen' : 'viewport',
      // The live screen only. Without the limit a real cmux sends the whole
      // scrollback (thousands of spans, 1–2 MB and a tenth of a second of its
      // main thread per poll) that this page does not draw.
      max_scrollback_rows: 0
    };
    // cmux's shared sizing: a report attached to each replay makes the terminal
    // take this screen's size while the terminal is open, and gives it back to
    // the Mac a few seconds after the reports stop (see phoneGrid in proto.js).
    if (phoneWidthActive()) {
      Object.assign(params, term.phoneGrid());
    }
    const res = await conn.request('mobile.terminal.replay', params);
    if (!res.ok) {
      term.status = P.describeError(res);
      term.loading = false;
      renderTerminalOverlay();
      return 2000;
    }
    const grid = P.decodeReplay(res.result);
    if (grid === null) {
      // cmux answers ok with no render_grid while a terminal has no live
      // surface yet (a workspace being restored): keep what is drawn and ask again.
      term.status = TEXT.notReady;
      term.loading = false;
      renderTerminalOverlay();
      return 1500;
    }
    // Ask before apply(): afterwards the model already has the frame's shape.
    const view = $('term-scroll');
    const reshaped = term.model.reshapes(grid);
    const wasAtEnd = view.scrollHeight - view.scrollTop - view.clientHeight < 40;
    const result = term.model.apply(grid);
    renderAltNotice(term.model.activeScreen === 'alternate');
    let delay = 600;
    if (result === P.ApplyResult.CHANGED) {
      term.unchanged = 0;
      delay = 350;
    } else {
      // Nothing new: ease off, but never slower than ~2.5 s so input still feels live.
      term.unchanged++;
      delay = term.unchanged < 4 ? 700 : (term.unchanged < 12 ? 1500 : 2500);
    }
    const first = term.loading;
    term.loading = false;
    term.status = '';
    if (first) {
      // A terminal too wide for the screen starts at a readable fixed size.
      // This only decides the starting mode: "适应宽度" stays a manual choice.
      const viewW = view.clientWidth || 360;
      if (state.fitWidth && P.tooWideToFit(viewW, grid.columns)) {
        state.fitWidth = false;
        $('fit-toggle').checked = false;
        lsSet(LS.fit, '0');
        if (!fitHintShown) {
          fitHintShown = true;
          toast('终端有 ' + grid.columns + ' 列，适应宽度会太小，已改用固定字号，可以左右滑动查看');
        }
      }
      relayoutTerminal();
      view.scrollTop = view.scrollHeight;
    } else if (reshaped) {
      // The grid was re-laid out (the Mac resized its window, or phone-width
      // mode switched on or off): the canvas has to follow, and a view that
      // showed the end of the terminal keeps showing it.
      relayoutTerminal();
      if (wasAtEnd) {
        view.scrollTop = view.scrollHeight;
      }
    } else {
      drawTerminal();
    }
    renderTerminalOverlay();
    return Math.max(50, delay - (Date.now() - started));
  }

  // ---------------------------------------------------------------- terminal rendering

  const canvas = $('term-canvas');
  const ctx = canvas.getContext('2d');

  function fontPx() {
    // In phone-width mode the grid is drawn at the chosen font size; in
    // fit-width mode the cells (and so the text) are sized by the view.
    if (phoneWidthActive()) {
      return Math.max(4, state.fontSize);
    }
    return Math.max(4, Math.round(state.fitWidth ? term.cellH * 0.72 : state.fontSize));
  }

  function fontFor(style, px) {
    return (style.italic ? 'italic ' : '') + (style.bold ? 'bold ' : '') + px + 'px ' + FONT_FAMILY;
  }

  let fitHintShown = false;

  /** True when the connected cmux supports laying the terminal out at a client's size. */
  function sharedSizing() {
    const host = state.host;
    return host !== null && host.capabilities.indexOf(CAP_SHARED_SIZING) >= 0;
  }

  /** True when the terminal is being laid out at this screen's size (cmux shared sizing). */
  function phoneWidthActive() {
    // Phone-width reports a viewport, which re-lays the terminal out on the Mac.
    return !state.readOnly && state.phoneWidth && sharedSizing();
  }

  /** Turns phone-width mode on or off; the next replay carries or drops the size report. */
  function setPhoneWidth(on) {
    on = !!on && sharedSizing();
    state.phoneWidth = on;
    lsSet(LS.phone, on ? '1' : '0');
    $('phone-toggle').checked = on;
    term.loading = true;
    term.poller.kick();
  }

  /**
   * The size report for phone-width mode: a grid that fills the terminal view
   * at the current font size. The grid is drawn with the same font (see
   * relayoutTerminal), so the canvas comes out exactly the view's size.
   */
  term.phoneGrid = function () {
    const view = $('term-scroll');
    const viewW = termViewWidth();
    const viewH = (view.clientHeight || 640) - 2 * TERM_PAD_X;
    const mWidth = measureCell();
    const grid = P.phoneGrid(viewW, viewH, state.fontSize, mWidth);
    return {
      client_id: state.clientId,
      viewport_columns: grid.columns,
      viewport_rows: grid.rows,
      device_kind: 'phone',
      device_name: 'cmux Harmony (web)'
    };
  };

  /** Width of one terminal cell at the user's chosen font size. */
  function measureCell() {
    ctx.font = state.fontSize + 'px ' + FONT_FAMILY;
    return ctx.measureText('M').width;
  }

  // The grid keeps this much room from the screen edges, like the native app;
  // a first column flush against the bezel reads as clipped.
  const TERM_PAD_X = 6;

  /** Width the grid may fill: the view minus the room kept at both edges. */
  function termViewWidth() {
    return ($('term-scroll').clientWidth || 360) - 2 * TERM_PAD_X;
  }

  function relayoutTerminal() {
    const model = term.model;
    if (model.columns <= 0 || model.rows <= 0) {
      return;
    }
    const viewW = termViewWidth();
    let cells;
    if (phoneWidthActive()) {
      // The grid was sized for this screen at this font: draw it at that font
      // so it fills the view exactly, whatever the fit-width switch says.
      cells = P.fixedCells(state.fontSize, measureCell());
    } else if (state.fitWidth) {
      cells = P.fitCells(viewW, model.columns);
    } else {
      cells = P.fixedCells(state.fontSize, measureCell());
    }
    const cw = cells.width;
    const ch = cells.height;
    term.cellW = cw;
    term.cellH = ch;
    const dpr = window.devicePixelRatio || 1;
    const w = cw * model.columns;
    // While looking back, the canvas also holds the history rows above the screen.
    const h = ch * (term.history.isEmpty ? model.rows : term.history.rowCount);
    canvas.style.width = w + 'px';
    canvas.style.height = h + 'px';
    canvas.style.marginLeft = TERM_PAD_X + 'px';
    canvas.style.marginRight = TERM_PAD_X + 'px';
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(h * dpr);
    drawTerminal();
  }

  // Every grapheme cluster is drawn at its own cell column, with maxWidth
  // squeezing wide glyphs into their cells, so alignment never depends on the font.
  function drawTerminal() {
    const model = term.model;
    // While looking back, the rows come from the frozen picture (history above
    // the screen, the screen below) instead of the live grid; colours and
    // cursor still belong to the live model, which is the same terminal.
    const h = term.history.isEmpty ? null : term.history;
    const columns = h === null ? model.columns : h.columnCount;
    const rowCount = h === null ? model.rows : h.rowCount;
    const cw = term.cellW;
    const ch = term.cellH;
    const dpr = window.devicePixelRatio || 1;
    // The backing store must match the CSS size times the current pixel ratio;
    // browsers can change the ratio (zoom, moving between screens), which
    // would otherwise stretch and clip the picture.
    const wantW = Math.round(cw * Math.max(columns, 1) * dpr);
    const wantH = Math.round(ch * Math.max(rowCount, 1) * dpr);
    if (canvas.width !== wantW || canvas.height !== wantH) {
      canvas.width = wantW;
      canvas.height = wantH;
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const bg = model.background || FALLBACK_BG;
    const fgDefault = model.foreground || FALLBACK_FG;
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    if (columns <= 0 || rowCount <= 0) {
      return;
    }
    ctx.textBaseline = 'middle';
    ctx.textAlign = 'left';
    const px = fontPx();
    for (let row = 0; row < rowCount; row++) {
      const spans = h === null ? model.spansForRow(row) : h.rowAt(row).spans;
      if (spans.length === 0) {
        continue;
      }
      const top = row * ch;
      const mid = top + ch / 2;
      for (const span of spans) {
        if (span.text.length === 0) {
          continue;
        }
        const clusters = P.layoutSpan(span.text, span.column);
        if (clusters.length === 0) {
          continue;
        }
        let endCol = span.column;
        for (const c of clusters) {
          endCol = Math.max(endCol, c.column + c.width);
        }
        const x0 = span.column * cw;
        const wSpan = (endCol - span.column) * cw;
        // A style the picture does not list falls back to the live model's default.
        const style = h === null ? model.styleFor(span.styleId) : (h.styleFor(span.styleId) || model.styleFor(span.styleId));
        let fg = style.foreground || fgDefault;
        let bgSpan = style.background || bg;
        if (style.inverse) {
          const swap = fg;
          fg = bgSpan;
          bgSpan = swap;
        }
        if (bgSpan !== bg) {
          ctx.fillStyle = bgSpan;
          ctx.fillRect(x0, top, wSpan, ch);
        }
        if (!style.invisible) {
          ctx.font = fontFor(style, px);
          ctx.fillStyle = fg;
          ctx.globalAlpha = style.faint ? 0.55 : 1;
          for (const c of clusters) {
            ctx.fillText(c.text, c.column * cw, mid, c.width * cw);
          }
          ctx.globalAlpha = 1;
        }
        if (style.underline || style.strikethrough) {
          ctx.strokeStyle = fg;
          ctx.lineWidth = 1;
          ctx.beginPath();
          if (style.underline) {
            ctx.moveTo(x0, top + ch - 1);
            ctx.lineTo(x0 + wSpan, top + ch - 1);
          }
          if (style.strikethrough) {
            ctx.moveTo(x0, mid);
            ctx.lineTo(x0 + wSpan, mid);
          }
          ctx.stroke();
        }
      }
    }
    const cur = model.cursor;
    if (cur !== null && cur.visible) {
      // In the picture the screen starts below the history rows.
      const screenAt = h === null ? 0 : h.historyCount;
      ctx.fillStyle = fgDefault;
      ctx.globalAlpha = 0.45;
      ctx.fillRect(cur.column * cw, (screenAt + cur.row) * ch, cw, ch);
      ctx.globalAlpha = 1;
    }
  }

  // ---------------------------------------------------------------- looking back
  // The history above the screen, as the official app's local scrollback lets
  // the user read back: a frame fetched with max_scrollback_rows becomes a
  // frozen picture (history rows above, the screen below) that the live polls
  // do not touch until the user is back at the bottom.

  /** Whether the end of the picture (the live screen's last row) is in view. */
  function showsEnd() {
    const view = $('term-scroll');
    return view.scrollHeight - view.scrollTop - view.clientHeight < term.cellH;
  }

  /**
   * Fetches the rows above the screen and freezes them with the screen as the
   * picture to show (anchor "screen" with max_scrollback_rows: a pure read, the
   * Mac's own view is untouched). The first fetch reaches back a little, each
   * further one twice as far, up to the cap; the picture takes the live grid's
   * place with the screen where it was, so the rows under the finger do not
   * jump. Reaching the top of the picture asks for the next fetch.
   */
  async function fetchHistory() {
    if (term.historyLoading || term.onAltScreen || term.model.isEmpty() || !ready()) {
      return;
    }
    const rows = P.nextHistoryRows(term.historyRows);
    if (rows === 0) {
      // The cap was reached: say so once, then stay quiet until the picture is let go.
      if (!term.historyEndShown) {
        term.historyEndShown = true;
        toast(TEXT.historyEnd);
      }
      return;
    }
    const surfaceId = state.opened.surfaceId;
    if (surfaceId === '') {
      return;
    }
    term.historyLoading = true;
    renderHistoryUI();
    try {
      const params = {
        surface_id: surfaceId,
        anchor: screenAnchor() ? 'screen' : 'viewport',
        max_scrollback_rows: rows
      };
      // The same size report as the live polls, so in phone-width mode the
      // history comes laid out at this screen's width too.
      if (phoneWidthActive()) {
        Object.assign(params, term.phoneGrid());
      }
      const res = await conn.request('mobile.terminal.replay', params);
      if (!res.ok) {
        toast(P.describeError(res));
        return;
      }
      const grid = P.decodeReplay(res.result);
      if (grid === null || !term.history.fits(grid, term.model.columns, term.model.rows)) {
        // Not the terminal as it is on screen (it was re-laid out meanwhile): nothing to show.
        return;
      }
      if (grid.scrollbackRows === 0) {
        // The terminal has no history: do not ask again for this one.
        term.historyRows = P.HISTORY_MAX_ROWS;
        toast(TEXT.historyEnd);
        return;
      }
      // Fewer rows than asked for means the whole history is in hand.
      const complete = grid.scrollbackRows < rows;
      const view = $('term-scroll');
      const before = term.history.historyCount;
      const keepAt = view.scrollTop;
      term.history.attach(grid);
      term.historyRows = complete ? P.HISTORY_MAX_ROWS : rows;
      term.historyEndShown = false;
      term.inHistory = true;
      term.historyAtEnd = false;
      relayoutTerminal();
      // The screen's first row was at BEFORE rows from the top of the picture
      // and is now at historyCount: move the view by the difference so it stays put.
      const grown = (term.history.historyCount - before) * term.cellH;
      term.historySettleUntil = Date.now() + 400;
      view.scrollTop = keepAt + grown;
      setTimeout(() => {
        if (!term.history.isEmpty) {
          term.historyAtEnd = showsEnd();
          renderHistoryUI();
        }
      }, 450);
    } finally {
      term.historyLoading = false;
      renderHistoryUI();
    }
  }

  function clearHistory() {
    term.history.clear();
    term.historyRows = 0;
    term.historyEndShown = false;
    term.inHistory = false;
    term.historyAtEnd = true;
  }

  /** Lets the frozen picture go: the live grid is on screen again and catches up at once. */
  function leaveHistory() {
    if (term.history.isEmpty) {
      return;
    }
    clearHistory();
    relayoutTerminal();
    $('term-scroll').scrollTop = $('term-scroll').scrollHeight;
    // The picture shrinking can land the view at the top (a grid shorter than
    // the view): that is not the user reaching it, so nothing is fetched for a moment.
    term.historySettleUntil = Date.now() + 400;
    term.poller.kick();
    renderHistoryUI();
  }

  /**
   * What the scroll view reports while the picture is shown. Scrolling down
   * back to the end of the screen lets the picture go, as on the official app;
   * the rows that arrive with the picture and while it settles are not the user.
   */
  function onTermScroll() {
    const view = $('term-scroll');
    const down = view.scrollTop > term.lastScrollTop;
    term.lastScrollTop = view.scrollTop;
    if (term.history.isEmpty || Date.now() < term.historySettleUntil) {
      return;
    }
    const atEnd = showsEnd();
    term.historyAtEnd = atEnd;
    if (atEnd && down) {
      leaveHistory();
    } else {
      renderHistoryUI();
    }
  }

  /** The history entry, the way back and the loading note follow the state. */
  function renderHistoryUI() {
    const live = state.screen === 'terminal' && state.opened.macSurfaceId === '';
    // Looking back is a read, so a read-only pairing has it too; the alternate
    // screen has no scrollback, and in the picture the way back replaces the entry.
    $('term-history').classList.toggle('hidden', !live || term.onAltScreen || term.inHistory || term.model.isEmpty());
    $('term-bottom').classList.toggle('hidden', !live || !term.inHistory || term.historyAtEnd);
    $('term-history-loading').classList.toggle('hidden', !term.historyLoading);
  }

  function renderTerminalOverlay() {
    const node = $('term-overlay');
    if (term.loading) {
      node.textContent = TEXT.loading;
      node.classList.remove('hidden');
    } else if (term.status !== '') {
      node.textContent = term.status;
      node.classList.remove('hidden');
    } else {
      node.classList.add('hidden');
    }
  }

  function resetTerminal() {
    term.model = new P.GridModel();
    clearHistory();
    term.unchanged = 0;
    term.loading = true;
    term.status = '';
    renderAltNotice(false);
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    renderTerminalOverlay();
  }

  /**
   * The orange notice the official app shows while a full-screen app owns the
   * terminal (the alternate screen): its size mirrors the Mac's exactly and
   * scrolling is less smooth. Hidden once the user chose "Don't show again".
   */
  function renderAltNotice(on) {
    term.onAltScreen = on;
    $('alt-notice').classList.toggle('hidden', !on || state.altNoticeDismissed);
    renderHistoryUI();
  }

  function stepFont(delta) {
    if (phoneWidthActive()) {
      // The grid is re-laid out for the new size, so the terminal stays exactly
      // as wide as the screen: fewer columns for a bigger font.
      state.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, state.fontSize + delta));
      lsSet(LS.font, String(state.fontSize));
      term.loading = true;
      term.poller.kick();
      showFontHud();
      return;
    }
    if (state.fitWidth) {
      // Leaving fit mode starts from the size that was on screen.
      state.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, fontPx()));
    }
    state.fitWidth = false;
    $('fit-toggle').checked = false;
    state.fontSize = Math.max(MIN_FONT, Math.min(MAX_FONT, state.fontSize + delta));
    lsSet(LS.font, String(state.fontSize));
    lsSet(LS.fit, '0');
    relayoutTerminal();
    showFontHud();
  }

  /**
   * The centered "字号 N" reading with a way back to the default, as the
   * native app shows for a pinch or the A± buttons; fades after 1.6 s.
   */
  let fontHudTimer = -1;
  function showFontHud() {
    $('font-hud-text').textContent = TEXT.fontHud.replace('%d', String(state.fontSize));
    $('font-hud').classList.remove('hidden');
    if (fontHudTimer !== -1) {
      clearTimeout(fontHudTimer);
    }
    fontHudTimer = setTimeout(() => {
      $('font-hud').classList.add('hidden');
      fontHudTimer = -1;
    }, 1600);
  }

  /** Back to the display the app ships with (the HUD's 恢复默认). */
  function resetFont() {
    state.fontSize = 13;
    state.fitWidth = true;
    lsSet(LS.font, String(state.fontSize));
    lsSet(LS.fit, '1');
    $('fit-toggle').checked = true;
    $('font-hud').classList.add('hidden');
    relayoutTerminal();
  }

  // ---------------------------------------------------------------- rendering

  function render() {
    renderHeader();
    renderBanner();
    renderScreen();
  }

  function renderHeader() {
    const dot = $('status-dot');
    const label = $('status-text');
    dot.className = 'dot';
    if (state.token === '') {
      label.textContent = TEXT.offline;
    } else if (state.connState === 'connected') {
      if (state.upstream.rpcConnected) {
        dot.classList.add('ok');
        label.textContent = TEXT.connected;
      } else {
        dot.classList.add('warn');
        label.textContent = TEXT.connecting;
      }
    } else if (state.connState === 'connecting') {
      dot.classList.add('warn');
      label.textContent = TEXT.connecting;
    } else {
      label.textContent = TEXT.disconnected;
    }
    let name = state.name;
    if (name === '' && state.host !== null) {
      name = state.host.macDisplayName;
    }
    $('host-name').textContent = name;

    const paired = state.token !== '';
    $('nav-back').classList.toggle('hidden', state.screen !== 'terminal' && state.screen !== 'feed' && state.screen !== 'notifications');
    // On the terminal page the back button carries how many other workspaces are unread.
    const others = state.screen === 'terminal' ? P.unreadWorkspaceCount(state.workspaces, state.opened.workspaceId) : 0;
    const backBadge = $('nav-back-badge');
    backBadge.textContent = P.badgeCount(others);
    backBadge.classList.toggle('hidden', others === 0);
    $('nav-back').setAttribute('aria-label', others > 0 ? '返回，' + others + ' 个未读工作区' : '返回');
    $('nav-refresh').classList.toggle('hidden', state.screen !== 'list');
    const ro = $('nav-ro');
    ro.classList.toggle('hidden', !paired || state.screen === 'pair');
    ro.textContent = state.readOnly ? TEXT.roBadge : TEXT.rwBadge;
    ro.classList.toggle('on', state.readOnly);
    $('nav-feed').classList.toggle('hidden', !paired || state.screen === 'feed' || state.screen === 'terminal');
    const badge = $('feed-badge');
    badge.textContent = state.feed.length > 99 ? '99+' : String(state.feed.length);
    badge.classList.toggle('hidden', state.feed.length === 0);
    $('nav-notifications').classList.toggle('hidden', !paired || state.screen === 'notifications' || state.screen === 'terminal');
    const unreadNotifications = state.notifications.filter((n) => !n.isRead).length;
    const notifBadge = $('notification-badge');
    notifBadge.textContent = unreadNotifications > 99 ? '99+' : String(unreadNotifications);
    notifBadge.classList.toggle('hidden', unreadNotifications === 0);
  }

  /** Shows or hides what a read-only pairing must not offer; call after renderHeader/renderScreen. */
  function applyReadOnlyUI() {
    const ro = state.readOnly;
    // A Mac surface's card has nothing to type into: no key bar, no read-only note either.
    const showingSurface = state.opened.macSurfaceId !== '';
    $('term-inputs').classList.toggle('hidden', ro || showingSurface);
    $('term-readonly').classList.toggle('hidden', !ro || showingSurface);
    $('phone-switch').classList.toggle('hidden', ro);
    $('ws-new').classList.toggle('hidden', ro);
    renderHistoryUI();
  }

  function renderBanner() {
    const node = $('banner');
    const show = state.token !== '' && state.connState === 'connected' && !state.upstream.rpcConnected;
    node.classList.toggle('hidden', !show);
    if (show) {
      node.textContent = state.upstream.refused ? TEXT.refused : TEXT.upstreamDown;
    }
  }

  function renderScreen() {
    if (state.screen === 'list') {
      renderWorkspaces();
    } else if (state.screen === 'feed') {
      renderFeed();
    } else if (state.screen === 'notifications') {
      renderNotifications();
    } else if (state.screen === 'terminal') {
      renderTermSheet();
      renderMacSurface();
    }
    applyReadOnlyUI();
  }

  function showScreen(name) {
    state.screen = name;
    const screens = {
      pair: 'screen-pair', list: 'screen-list', terminal: 'screen-terminal', feed: 'screen-feed',
      notifications: 'screen-notifications'
    };
    for (const key of Object.keys(screens)) {
      $(screens[key]).classList.toggle('hidden', key !== name);
    }
    if (name === 'terminal') {
      term.poller.start(500);
      term.poller.kick();
    } else {
      term.poller.stop();
    }
    // The timeline is only kept fresh while the approvals page shows it.
    showTimeline(name === 'feed' && state.connState === 'connected');
    showNotifications(name === 'notifications' && state.connState === 'connected');
    render();
  }

  /**
   * The list as the Mac sidebar groups it: a line per group that stands for the
   * group's anchor workspace, the other members indented under it, ungrouped
   * rows in between — all in the Mac's order (see projectWorkspaceSections).
   */
  function renderWorkspaces() {
    const list = $('workspace-list');
    list.textContent = '';
    // The first answer not in yet: loading, not empty — they look the same
    // otherwise (the official app distinguishes them too).
    $('ws-empty').classList.toggle('hidden', state.workspacesLoaded && state.workspaces.length > 0);
    $('ws-empty').textContent = state.workspacesLoaded ? '还没有工作区' : TEXT.wsLoading;
    // The query or the unread filter hid every row. A filter that hides
    // everything offers the way back; a query that matches nothing only says
    // so, as "show all" would not help it.
    const searching = state.query.trim() !== '';
    const filteredEmpty = state.workspaces.length > 0 && filterActive() && state.sections.length === 0;
    $('ws-filter-empty').classList.toggle('hidden', !filteredEmpty);
    $('ws-filter-empty-text').textContent = searching ? TEXT.searchEmpty : TEXT.unreadEmpty;
    $('ws-show-all').classList.toggle('hidden', searching);
    $('ws-unread').classList.toggle('on', state.unreadOnly);
    $('ws-unread').setAttribute('aria-pressed', state.unreadOnly ? 'true' : 'false');
    for (const s of state.sections) {
      if (s.kind === P.SECTION_GROUP) {
        list.appendChild(renderGroupHeader(s));
        continue;
      }
      const ws = s.ws;
      const row = el('button', 'ws' + (s.group !== null ? ' member' : ''));
      row.type = 'button';
      row.dataset.wsId = ws.id;
      const main = el('div', 'ws-main');
      const title = el('div', 'ws-title' + (ws.isSelected ? ' selected' : ''));
      if (ws.isPinned) {
        title.appendChild(el('span', 'tag', TEXT.pinned));
      }
      title.appendChild(document.createTextNode(truncate(ws.title !== '' ? ws.title : ws.currentDirectory, 48)));
      main.appendChild(title);
      // The name repeats in this list: the directory tells the rows apart.
      if (s.showDirectory && ws.currentDirectory !== '') {
        main.appendChild(el('div', 'ws-dir', P.lastPathSegment(ws.currentDirectory)));
      }
      if (ws.preview !== '') {
        main.appendChild(el('div', 'ws-preview', ws.preview));
      }
      main.appendChild(el('div', 'ws-time', relativeTime(ws.lastActivityAt)));
      row.appendChild(main);
      if (ws.unreadCount > 0) {
        row.appendChild(el('span', 'unread', ws.unreadCount > 99 ? '99+' : String(ws.unreadCount)));
      }
      if (canManageWorkspaces()) {
        row.appendChild(el('button', 'ws-menu', '⋯'));
      }
      row.appendChild(el('span', 'chev', '›'));
      list.appendChild(row);
    }
  }

  /**
   * A group's line. Tapping it opens the anchor workspace (which has no row of
   * its own); the arrow collapses the group on this browser. The name is bold
   * while the anchor is the Mac's selection; the badge is the anchor's own
   * unread when expanded and the whole group's when collapsed.
   */
  function renderGroupHeader(s) {
    const ws = s.ws;
    const line = el('div', 'ws group');
    line.dataset.groupId = s.group.id;
    line.setAttribute('role', 'button');
    line.tabIndex = 0;
    const toggle = el('button', 'g-toggle', s.collapsed ? '▸' : '▾');
    toggle.type = 'button';
    toggle.setAttribute('aria-label', s.collapsed ? TEXT.expandGroup : TEXT.collapseGroup);
    toggle.setAttribute('aria-expanded', s.collapsed ? 'false' : 'true');
    line.appendChild(toggle);
    const main = el('div', 'ws-main');
    const title = el('div', 'ws-title' + (ws.isSelected ? ' selected' : ''));
    if (s.group.isPinned) {
      title.appendChild(el('span', 'tag', TEXT.pinned));
    }
    title.appendChild(document.createTextNode(truncate(s.group.name, 48)));
    main.appendChild(title);
    if (ws.preview !== '') {
      main.appendChild(el('div', 'ws-preview', ws.preview));
    }
    if (ws.lastActivityAt > 0) {
      main.appendChild(el('div', 'ws-time', relativeTime(ws.lastActivityAt)));
    }
    line.appendChild(main);
    if (s.unreadCount > 0) {
      line.appendChild(el('span', 'unread', s.unreadCount > 99 ? '99+' : String(s.unreadCount)));
    }
    if (canGroupActions()) {
      line.appendChild(el('button', 'ws-menu', '⋯'));
    }
    line.appendChild(el('span', 'chev', '›'));
    return line;
  }

  /**
   * The terminal menu, shaped like the official app's picker: every terminal
   * with the one on screen ticked, then "New Terminal" and "View as Text". The
   * title is the one the Mac sends; an untitled terminal is just "Terminal".
   */
  function renderTermSheet() {
    const ws = currentWorkspace();
    const list = $('term-sheet-list');
    list.textContent = '';
    const showingSurface = state.opened.macSurfaceId !== '';
    for (const t of ws === null ? [] : ws.terminals) {
      const row = el('button', 'term-row');
      row.type = 'button';
      row.setAttribute('role', 'menuitem');
      row.appendChild(el('span', 'name', t.title !== '' ? t.title : TEXT.terminalUntitled));
      // While a Mac surface stands in for the terminal, no terminal carries the tick.
      if (!showingSurface && t.surfaceId === state.opened.surfaceId) {
        row.appendChild(el('span', 'tick', '✓'));
      }
      row.addEventListener('click', () => {
        closeTermSheet();
        state.opened.macSurfaceId = '';
        switchTerminal(t.surfaceId);
      });
      list.appendChild(row);
    }
    // Surfaces the phone cannot draw: the official app's "Mac Surfaces",
    // listed as rows when the Mac does not stream browsers. Picking one shows
    // its card, with a way to have the Mac bring it forward.
    const surfaces = ws === null ? [] : ws.macSurfaces;
    if (surfaces.length > 0) {
      list.appendChild(el('div', 'sheet-label', TEXT.macSurfaces));
    }
    for (const s of surfaces) {
      const row = el('button', 'term-row');
      row.type = 'button';
      row.setAttribute('role', 'menuitem');
      row.appendChild(el('span', 'name', surfaceKindLabel(s.kind) + ' · ' + s.title));
      if (s.surfaceId === state.opened.macSurfaceId) {
        row.appendChild(el('span', 'tick', '✓'));
      }
      row.addEventListener('click', () => {
        closeTermSheet();
        state.opened.macSurfaceId = s.surfaceId;
        renderScreen();
        term.poller.kick();
      });
      list.appendChild(row);
    }
    // A split changes the Mac, so a read-only pairing does not offer it; and
    // with no key bar to set, the key settings stay out of its menu too.
    $('term-new').classList.toggle('hidden', state.readOnly);
    $('term-keys').classList.toggle('hidden', state.readOnly);
  }

  /** What a Mac surface is called on the phone; kinds the Mac may add fall back to "Mac surface". */
  function surfaceKindLabel(kind) {
    return TEXT.surfaceKinds[kind] || TEXT.surfaceOther;
  }

  function currentMacSurface() {
    const ws = currentWorkspace();
    if (ws === null || state.opened.macSurfaceId === '') {
      return null;
    }
    return ws.macSurfaces.find((s) => s.surfaceId === state.opened.macSurfaceId) || null;
  }

  /** The card for a Mac surface the phone cannot draw, in place of the terminal and its inputs. */
  function renderMacSurface() {
    const s = currentMacSurface();
    const showing = s !== null;
    const isTodo = showing && s.kind === 'todo' && s.todo !== null;
    $('mac-surface').classList.toggle('hidden', !showing || isTodo);
    $('todo-surface').classList.toggle('hidden', !isTodo);
    $('term-scroll').classList.toggle('hidden', showing);
    if (showing && !isTodo) {
      const kind = surfaceKindLabel(s.kind);
      $('mac-surface-kind').textContent = kind;
      $('mac-surface-title').textContent = s.title;
      $('mac-surface-hint').textContent = TEXT.surfaceHint.replace('%s', kind);
      $('mac-open').classList.toggle('hidden', !canFocusSurface());
    }
    if (isTodo) {
      $('todo-addrow').classList.toggle('hidden', state.readOnly);
      renderTodoSurface(s);
    }
  }

  /**
   * The todo surface as the checklist it is, like the official app's
   * TodoSurfaceView: the status lane with its menu, the progress, the items
   * (tap the state to cycle it, the text to edit, swipe-length delete on the
   * right) and the add field. The snapshot rides on the workspace list, so
   * every mutation is followed by a fresh fetch.
   */
  function renderTodoSurface(s) {
    const todo = s.todo !== null ? s.todo : P.NO_TODO;
    const ro = state.readOnly;
    const lane = TEXT.todoStatusLanes[todo.status] || todo.status;
    $('todo-status-label').textContent = todo.statusHidden ? '' : lane;
    $('todo-status').classList.toggle('hidden', todo.statusHidden || ro);
    const done = todo.items.filter((it) => it.state === 'completed').length;
    $('todo-progress').textContent = TEXT.todoProgress.replace('%d', done).replace('%d', todo.items.length);
    const list = $('todo-items');
    list.textContent = '';
    $('todo-empty').classList.toggle('hidden', todo.items.length > 0);
    for (const it of todo.items) {
      const row = el('div', 'todo-item' + (it.state === 'completed' ? ' completed' : ''));
      const stateBtn = el('button', 'todo-state');
      stateBtn.type = 'button';
      stateBtn.textContent = TEXT.todoStates[it.state] || '○';
      stateBtn.setAttribute('aria-label', it.state);
      if (!ro) {
        stateBtn.addEventListener('click', () => cycleTodoState(it));
      }
      row.appendChild(stateBtn);
      if (!ro && it.id === todoEditId) {
        // Editing is state, not a DOM swap: the workspace poller rebuilds this
        // list every couple of seconds, and a planted input would not survive
        // it. The draft lives with the id, so re-renders keep it.
        const input = el('input', 'todo-input-edit');
        input.type = 'text';
        input.maxLength = 500;
        input.value = todoDraft;
        input.addEventListener('input', () => {
          todoDraft = input.value;
        });
        const commit = () => {
          const value = todoDraft.trim();
          const id = it.id;
          todoEditId = '';
          todoDraft = '';
          if (value !== '' && value !== it.text) {
            todoRequest('workspace.todo.edit', { workspace_id: state.opened.workspaceId, id: id, text: value });
          } else {
            renderMacSurface();
          }
        };
        input.addEventListener('keydown', (ev) => {
          if (ev.key === 'Enter') {
            commit();
          }
        });
        input.addEventListener('blur', commit);
        row.appendChild(input);
      } else {
        const text = el('span', 'todo-text');
        text.textContent = it.text;
        row.appendChild(text);
        if (!ro) {
          text.addEventListener('click', () => {
            todoEditId = it.id;
            todoDraft = it.text;
            renderMacSurface();
            const active = $('todo-items').querySelector('.todo-input-edit');
            if (active !== null) {
              active.focus();
              active.select();
            }
          });
          const del = el('button', 'todo-del');
          del.type = 'button';
          del.textContent = '✕';
          del.setAttribute('aria-label', TEXT.todoDelete);
          del.addEventListener('click', () => todoRequest('workspace.todo.remove', { workspace_id: state.opened.workspaceId, id: it.id }));
          row.appendChild(del);
        }
      }
      list.appendChild(row);
    }
    // The workspace poller rebuilds this list every couple of seconds; while
    // the edit is on, hand the focus back so typing survives it.
    if (todoEditId !== '') {
      const active = list.querySelector('.todo-input-edit');
      if (active !== null) {
        const at = active.value.length;
        active.focus();
        active.setSelectionRange(at, at);
      }
    }
    $('todo-open').classList.toggle('hidden', !canFocusSurface());
  }

  /** The item being edited inline, and its draft; survive the poller's rebuilds. */
  let todoEditId = '';
  let todoDraft = '';

  function cycleTodoState(it) {
    const order = ['pending', 'in_progress', 'completed'];
    const next = order[(order.indexOf(it.state) + 1) % order.length];
    todoRequest('workspace.todo.set_state', { workspace_id: state.opened.workspaceId, id: it.id, state: next });
  }

  /** One todo mutation, then a fresh list: the snapshot rides on the workspace list. */
  async function todoRequest(method, params) {
    const res = await conn.request(method, params);
    if (res.ok) {
      workspacePoller.kick();
    } else {
      toast(P.describeError(res));
    }
  }

  /** The status lane menu: the five lanes plus Automatic, which clears the override. */
  function openTodoStatusMenu() {
    const s = currentMacSurface();
    if (s === null || s.todo === null) {
      return;
    }
    const list = $('todo-status-list');
    list.textContent = '';
    const lanes = Object.keys(TEXT.todoStatusLanes);
    for (const lane of lanes) {
      const btn = el('button', 'btn sheet-btn' + (s.todo.status === lane ? ' on' : ''));
      btn.type = 'button';
      btn.textContent = (s.todo.status === lane ? '✓ ' : '') + TEXT.todoStatusLanes[lane];
      btn.addEventListener('click', () => {
        $('todo-status-sheet').classList.add('hidden');
        todoRequest('workspace.status.set', { workspace_id: state.opened.workspaceId, status: lane });
      });
      list.appendChild(btn);
    }
    const auto = el('button', 'btn sheet-btn');
    auto.type = 'button';
    auto.textContent = TEXT.todoStatusAuto;
    auto.addEventListener('click', () => {
      $('todo-status-sheet').classList.add('hidden');
      todoRequest('workspace.status.set', { workspace_id: state.opened.workspaceId, status: 'auto' });
    });
    list.appendChild(auto);
    $('todo-status-sheet').classList.remove('hidden');
  }

  // ---------------------------------------------------------------- notifications

  /** The rows grouped by calendar day, newest first, like the official tab's day sections. */
  function notifDayLabel(ms) {
    const d = new Date(ms);
    const now = new Date();
    const day = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
    const diff = (day(now) - day(d)) / 86400000;
    if (diff === 0) {
      return TEXT.notifToday;
    }
    if (diff === 1) {
      return TEXT.notifYesterday;
    }
    return (d.getMonth() + 1) + '月' + d.getDate() + '日';
  }

  function renderNotifications() {
    const list = $('notif-list');
    list.textContent = '';
    const rows = state.notifUnreadOnly ? state.notifications.filter((n) => !n.isRead) : state.notifications;
    $('notif-empty').classList.toggle('hidden', rows.length > 0);
    $('notif-unread').classList.toggle('on', state.notifUnreadOnly);
    $('notif-unread').setAttribute('aria-pressed', state.notifUnreadOnly ? 'true' : 'false');
    const canAct = !state.readOnly;
    $('notif-mark-all').classList.toggle('hidden', !canAct);
    $('notif-clear-read').classList.toggle('hidden', !canAct);
    let day = '';
    for (const n of rows) {
      const label = notifDayLabel(n.createdAtMs);
      if (label !== day) {
        day = label;
        list.appendChild(el('div', 'notif-day', label));
      }
      list.appendChild(renderNotificationRow(n, canAct));
    }
  }

  /**
   * One notification row, shaped like the official tab's: the workspace is the
   * headline (agents reuse one generic title), the notification's own title
   * demotes to the secondary line, the body is the preview. Tapping opens the
   * workspace; mark-read and dismiss sit under the row.
   */
  function renderNotificationRow(n, canAct) {
    const ws = state.workspaces.find((w) => w.id === n.workspaceId);
    const headline = ws !== undefined && ws.title !== '' ? ws.title : (n.tabTitle !== '' ? n.tabTitle : n.title);
    const secondary = ws !== undefined && headline !== n.title ? n.title : '';
    const preview = n.body !== '' ? n.body : n.subtitle;
    const row = el('button', 'notif-row' + (n.isRead ? ' read' : ''));
    row.type = 'button';
    const top = el('div', 'notif-top');
    top.appendChild(el('span', 'notif-dot'));
    top.appendChild(el('span', 'notif-headline', truncate(headline, 32)));
    top.appendChild(el('span', 'notif-time', relativeTime(n.createdAtMs / 1000)));
    row.appendChild(top);
    if (secondary !== '') {
      row.appendChild(el('div', 'notif-preview', truncate(secondary, 40)));
    }
    if (preview !== '') {
      row.appendChild(el('div', 'notif-preview', truncate(preview, 64)));
    }
    if (canAct) {
      const actions = el('div', 'notif-actions');
      if (!n.isRead) {
        const read = el('button', 'btn');
        read.type = 'button';
        read.textContent = TEXT.notifMarkRead;
        read.addEventListener('click', async (ev) => {
          ev.stopPropagation();
          const res = await conn.request('notification.mark_read', { id: n.id });
          if (!res.ok) {
            toast(P.describeError(res));
          }
          await refreshNotifications();
        });
        actions.appendChild(read);
      }
      const dismiss = el('button', 'btn');
      dismiss.type = 'button';
      dismiss.textContent = TEXT.notifDismiss;
      dismiss.addEventListener('click', async (ev) => {
        ev.stopPropagation();
        const res = await conn.request('notification.dismiss', { id: n.id });
        if (!res.ok) {
          toast(P.describeError(res));
        }
        await refreshNotifications();
      });
      actions.appendChild(dismiss);
      row.appendChild(actions);
    }
    row.addEventListener('click', () => {
      if (ws !== undefined) {
        openWorkspace(ws);
      } else {
        toast(TEXT.notifOpenFailed);
      }
    });
    return row;
  }

  /** "Open on Mac": the Mac selects the workspace and focuses the surface there. */
  async function openOnMac() {
    const s = currentMacSurface();
    if (s === null || !ready()) {
      return;
    }
    const res = await conn.request('surface.focus', { workspace_id: state.opened.workspaceId, surface_id: s.surfaceId });
    if (res.ok) {
      toast(TEXT.openedOnMac);
    } else {
      toast(P.describeError(res));
    }
  }

  function openTermSheet() {
    renderTermSheet();
    $('term-sheet').classList.remove('hidden');
  }

  function closeTermSheet() {
    $('term-sheet').classList.add('hidden');
  }

  function switchTerminal(surfaceId) {
    if (surfaceId === state.opened.surfaceId) {
      return;
    }
    state.opened.surfaceId = surfaceId;
    resetTerminal();
    term.poller.kick();
    renderHistoryUI();
  }

  /** New Terminal: a split of the workspace's focused terminal; the phone opens the new one, the Mac keeps its selection. */
  async function newTerminal() {
    const ws = currentWorkspace();
    if (ws === null) {
      return;
    }
    if (!ready()) {
      toast(TEXT.disconnected);
      return;
    }
    const res = await conn.request('surface.split', { workspace_id: ws.id, direction: 'right', focus: false });
    if (!res.ok) {
      toast(P.describeError(res));
      return;
    }
    await refreshWorkspaces();
    const surfaceId = P.decodeSplitSurface(res.result);
    if (surfaceId !== '') {
      switchTerminal(surfaceId);
    }
  }

  /** View as Text: the terminal as selectable text, read from the Mac once. */
  async function openTextDialog() {
    if (state.opened.surfaceId === '') {
      toast(TEXT.noSurface);
      return;
    }
    if (!ready()) {
      toast(TEXT.disconnected);
      return;
    }
    const body = $('text-body');
    body.value = TEXT.textLoading;
    $('text-dialog').classList.remove('hidden');
    const res = await conn.request('surface.read_text', { surface_id: state.opened.surfaceId });
    body.value = res.ok ? P.decodeSurfaceText(res.result) : P.describeError(res);
  }

  async function copyAllText() {
    const body = $('text-body');
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(body.value);
      } else {
        // Without the async clipboard API: select the text and let the system copy it.
        body.focus();
        body.select();
        document.execCommand('copy');
      }
      toast(TEXT.copied);
    } catch (e) {
      toast(TEXT.copyFailed);
    }
  }

  /**
   * The approvals as a timeline: the pending rows as cards that can be
   * answered, the settled ones as dimmed rows with their conclusion (an
   * hourglass for an expired one). While the Mac cannot be reached, the rows
   * last synced stay under an "offline" banner so they are not mistaken for live.
   */
  function renderFeed() {
    const list = $('feed-list');
    list.textContent = '';
    $('feed-pending').classList.toggle('on', state.pendingOnly);
    $('feed-pending').setAttribute('aria-pressed', state.pendingOnly ? 'true' : 'false');
    $('feed-unavailable').classList.toggle('hidden', !state.feedUnavailable);
    const loading = !state.timelineLoaded && !state.feedUnavailable;
    $('feed-empty').classList.toggle('hidden', loading || state.feedUnavailable || feedRows().length > 0);
    $('feed-empty').textContent = state.pendingOnly ? '没有待处理的请求' : TEXT.feedTimelineEmpty;
    const offline = state.timeline.length > 0 && !ready();
    $('feed-offline').classList.toggle('hidden', !offline || state.feedUnavailable);
    if (loading) {
      list.appendChild(el('div', 'empty', TEXT.feedLoading));
      return;
    }
    for (const item of feedRows()) {
      list.appendChild(item.status === 'pending' ? renderCard(item) : renderSettledRow(item));
    }
  }

  /** The rows on screen: the pending list, or the whole timeline. */
  function feedRows() {
    return state.pendingOnly ? state.feed : state.timeline;
  }

  /** A row by id, whether it is on screen from the pending list or from the timeline. */
  function feedItemById(id) {
    return state.feed.find((it) => it.id === id) || state.timeline.find((it) => it.id === id) || undefined;
  }

  function epochSeconds(iso) {
    const ms = Date.parse(iso);
    return isNaN(ms) ? 0 : Math.floor(ms / 1000);
  }

  /** An answered or expired request: it keeps its place in the timeline with its conclusion. */
  function renderSettledRow(item) {
    const card = el('article', 'card settled');
    card.dataset.itemId = item.id;
    const conclusion = P.conclusionOf(item);
    const head = el('div', 'card-head');
    head.appendChild(el('span', 'kind', TEXT.kinds[item.kind] || item.kind));
    if (item.workspaceTitle !== '') {
      head.appendChild(el('span', '', truncate(item.workspaceTitle, 24)));
    }
    head.appendChild(el('span', 'spacer'));
    head.appendChild(el('span', '', relativeTime(epochSeconds(item.resolvedAt !== '' ? item.resolvedAt : item.createdAt))));
    if (item.surfaceId !== '') {
      const open = el('button', 'link', TEXT.openTerminal);
      open.type = 'button';
      open.dataset.act = 'open';
      head.appendChild(open);
    }
    card.appendChild(head);
    let title = item.title;
    if (item.kind === P.FEED_KIND.QUESTION) {
      title = item.questions.length > 0 && item.questions[0].header !== '' ? item.questions[0].header : item.questionPrompt;
    } else if (item.kind === P.FEED_KIND.EXIT_PLAN) {
      title = item.planSummary;
    } else if (item.toolName !== '') {
      title = item.toolName;
    }
    if (title !== '') {
      card.appendChild(el('div', 'card-title settled-title', truncate(title, 160)));
    }
    const line = el('div', 'conclusion');
    line.appendChild(el('span', 'mark', conclusion === 'expired' ? '⌛' : (conclusion === 'denied' ? '✕' : '✓')));
    line.appendChild(el('span', '', TEXT.conclusions[conclusion] || TEXT.conclusions.approved));
    if (item.decisionFeedback !== '') {
      // A plan sent back says why, as the Mac's card shows the reason.
      line.appendChild(el('span', 'feedback', truncate(item.decisionFeedback, 120)));
    }
    card.appendChild(line);
    return card;
  }

  function modeButton(label, mode, danger) {
    const b = el('button', 'btn', label);
    b.type = 'button';
    b.dataset.act = 'reply';
    b.dataset.mode = mode;
    // A read-only pairing cannot answer; the request path would refuse it anyway.
    b.disabled = state.readOnly;
    if (danger) {
      b.classList.add('danger');
    }
    return b;
  }

  function renderCard(item) {
    const card = el('article', 'card');
    card.dataset.itemId = item.id;

    const head = el('div', 'card-head');
    head.appendChild(el('span', 'kind', TEXT.kinds[item.kind] || item.kind));
    if (item.workspaceTitle !== '') {
      head.appendChild(el('span', '', truncate(item.workspaceTitle, 24)));
    }
    head.appendChild(el('span', 'spacer'));
    if (state.readOnly) {
      head.appendChild(el('span', 'kind ro', TEXT.roBadge));
    }
    if (item.surfaceId !== '') {
      const open = el('button', 'link', TEXT.openTerminal);
      open.type = 'button';
      open.dataset.act = 'open';
      head.appendChild(open);
    }
    card.appendChild(head);

    if (item.title !== '') {
      card.appendChild(el('div', 'card-title', item.title));
    }

    if (item.kind === P.FEED_KIND.PERMISSION) {
      if (item.toolName !== '') {
        card.appendChild(el('div', 'q-head', item.toolName));
      }
      if (item.toolInput !== '') {
        const pre = el('pre', 'tool' + (state.expanded.has(item.id) ? ' open' : ''));
        pre.textContent = item.toolInput;
        card.appendChild(pre);
        const toggle = el('button', 'expand', state.expanded.has(item.id) ? TEXT.collapse : TEXT.expand);
        toggle.type = 'button';
        toggle.dataset.act = 'expand';
        card.appendChild(toggle);
      }
      // 允许一次 is the primary action; 始终允许 and 拒绝 stay flat; the
      // stronger grants (全部允许, bypass) hide behind 更多, like the native
      // card's overflow menu.
      const btns = el('div', 'btns');
      const once = modeButton(TEXT.modes.once, 'once', false);
      once.classList.add('primary');
      btns.appendChild(once);
      btns.appendChild(modeButton(TEXT.modes.always, 'always', false));
      btns.appendChild(modeButton(TEXT.modes.deny, 'deny', true));
      const more = el('button', 'btn', TEXT.more);
      more.type = 'button';
      more.dataset.act = 'overflow';
      more.disabled = state.readOnly;
      btns.appendChild(more);
      card.appendChild(btns);
      const extra = el('div', 'btns overflow' + (state.feedOverflow.has(item.id) ? '' : ' hidden'));
      extra.appendChild(modeButton(TEXT.modes.all, 'all', false));
      extra.appendChild(modeButton(TEXT.modes.bypassPermissions, 'bypass', false));
      card.appendChild(extra);
    } else if (item.kind === P.FEED_KIND.QUESTION) {
      // One draft per question, like the native card and the Mac's own: picking an
      // option or typing a custom answer, never both for the same question.
      const drafts = itemDrafts(item);
      if (item.questions.length === 0 && item.questionPrompt !== '') {
        card.appendChild(el('div', 'q-prompt', item.questionPrompt));
      }
      item.questions.forEach((q, qi) => {
        const draft = drafts[qi];
        if (q.header !== '') {
          card.appendChild(el('div', 'q-head', q.header));
        }
        if (q.prompt !== '') {
          card.appendChild(el('div', 'q-prompt', q.prompt));
        }
        for (const o of q.options) {
          const picked = draft.optionIds.indexOf(o.id) >= 0;
          const opt = el('button', 'opt' + (picked ? ' sel' : ''));
          opt.type = 'button';
          opt.dataset.act = 'opt';
          opt.dataset.q = String(qi);
          opt.dataset.opt = o.id;
          opt.appendChild(el('span', 'mark', q.multiSelect ? (picked ? '☑' : '☐') : (picked ? '●' : '○')));
          const main = el('span', 'opt-main');
          main.appendChild(el('span', '', o.label));
          if (o.description !== '') {
            main.appendChild(el('span', 'opt-desc', o.description));
          }
          opt.appendChild(main);
          card.appendChild(opt);
        }
        // "Other": type the answer instead of picking one, as the official app's custom answer.
        const custom = el('div', 'opt opt-custom');
        const customOn = draft.optionIds.indexOf(P.CUSTOM_ANSWER_ID) >= 0;
        custom.appendChild(el('span', 'mark', q.multiSelect ? (customOn ? '☑' : '☐') : (customOn ? '●' : '○')));
        const input = el('input', 'input custom-input');
        input.type = 'text';
        input.autocomplete = 'off';
        input.placeholder = TEXT.customAnswer;
        input.value = draft.customText;
        input.disabled = state.readOnly;
        input.dataset.act = 'custom';
        input.dataset.q = String(qi);
        custom.appendChild(input);
        card.appendChild(custom);
      });
      const submit = el('button', 'btn primary', TEXT.submit);
      submit.type = 'button';
      submit.dataset.act = 'submit';
      submit.disabled = state.readOnly || P.composeQuestionSelections(item.questions, drafts) === null;
      card.appendChild(submit);
    } else if (item.kind === P.FEED_KIND.EXIT_PLAN) {
      if (item.planSummary !== '') {
        card.appendChild(el('div', 'q-prompt', item.planSummary));
      }
      // The agent's default mode is the primary action; the other modes and
      // 拒绝 hide behind 更多, like the native card. 修改意见 sends `manual`
      // with the typed text as its feedback (the Mac shows it as the block
      // reason), so it keeps its own input under the buttons.
      const planModes = ['ultraplan', 'bypassPermissions', 'autoAccept', 'manual'];
      const def = planModes.indexOf(item.defaultMode) >= 0 ? item.defaultMode : 'manual';
      const btns = el('div', 'btns');
      const primary = modeButton(TEXT.modes[def], def, false);
      primary.classList.add('primary');
      btns.appendChild(primary);
      const more = el('button', 'btn', TEXT.more);
      more.type = 'button';
      more.dataset.act = 'overflow';
      more.disabled = state.readOnly;
      btns.appendChild(more);
      card.appendChild(btns);
      const extra = el('div', 'btns overflow' + (state.feedOverflow.has(item.id) ? '' : ' hidden'));
      for (const m of planModes) {
        if (m !== def) {
          extra.appendChild(modeButton(TEXT.modes[m], m, false));
        }
      }
      extra.appendChild(modeButton(TEXT.modes.deny, 'deny', true));
      card.appendChild(extra);
      const revise = el('div', 'btns revise');
      const input = el('input', 'input revise-input');
      input.type = 'text';
      input.autocomplete = 'off';
      input.placeholder = TEXT.revisePlaceholder;
      input.disabled = state.readOnly;
      const send = el('button', 'btn', TEXT.reviseSubmit);
      send.type = 'button';
      send.dataset.act = 'revise';
      send.disabled = state.readOnly;
      revise.appendChild(input);
      revise.appendChild(send);
      card.appendChild(revise);
    }
    return card;
  }

  // ---------------------------------------------------------------- workspace management

  let menuId = '';

  async function workspaceRequest(method, params) {
    if (!ready()) {
      toast(TEXT.disconnected);
      return false;
    }
    const res = await conn.request(method, params);
    if (!res.ok) {
      toast(P.describeError(res));
      return false;
    }
    workspacePoller.kick();
    return true;
  }

  function openSheet(ws) {
    menuId = ws.id;
    $('ws-sheet-title').textContent = ws.title !== '' ? ws.title : ws.currentDirectory;
    // The group actions: a member can become the group's header and can leave; an
    // anchor is its group's head and stays, anything else can join another group.
    const group = groupOf(ws);
    const groups = canGroupActions();
    $('ws-set-anchor').classList.toggle('hidden', !groups || group === null || isAnchor(ws));
    // iOS does not offer "remove from group" on an anchor: moving it out would
    // leave its order unchanged, so the Mac rejects it anyway.
    $('ws-ungroup').classList.toggle('hidden', !groups || group === null || isAnchor(ws));
    $('ws-move').classList.toggle('hidden', !groups || isAnchor(ws));
    $('ws-pin').textContent = ws.isPinned ? TEXT.unpin : TEXT.pin;
    $('ws-pin').classList.toggle('hidden', !canWorkspaceAction());
    $('ws-rename').classList.toggle('hidden', !canRenameWorkspace());
    $('ws-close').classList.toggle('hidden', !canCloseWorkspace());
    $('ws-sheet').classList.remove('hidden');
  }

  function closeSheet() {
    $('ws-sheet').classList.add('hidden');
    menuId = '';
  }

  function sheetWorkspace() {
    return state.workspaces.find((w) => w.id === menuId) || null;
  }

  // ---------------------------------------------------------------- groups
  // The group verbs of the local socket stand in for the official channel's
  // aggregated workspace.group.action; every change is followed by a fresh list.

  let groupMenuId = '';
  let moveId = '';
  let dialogGroupId = '';

  function groupById(id) {
    return state.groups.find((g) => g.id === id) || null;
  }

  /**
   * A group's menu, shaped like the official app's header menu: pin, rename,
   * a new workspace in it, ungroup (keep the workspaces) and delete (close
   * them), the last two behind a confirmation; a pinned group cannot be
   * ungrouped. Below, the anchor workspace's own actions, since the header is
   * its line and it has no row of its own.
   */
  function openGroupSheet(g) {
    groupMenuId = g.id;
    $('group-sheet-title').textContent = g.name;
    $('group-pin').textContent = g.isPinned ? TEXT.groupUnpin : TEXT.groupPin;
    $('group-ungroup').classList.toggle('hidden', g.isPinned);
    const anchor = state.workspaces.find((w) => w.id === g.anchorWorkspaceId) || null;
    const hasAnchorActions = anchor !== null && (canWorkspaceAction() || canRenameWorkspace() || canCloseWorkspace());
    $('group-anchor-heading').classList.toggle('hidden', !hasAnchorActions);
    if (anchor !== null) {
      $('group-anchor-heading').textContent = TEXT.groupAnchor.replace('%s', anchor.title !== '' ? anchor.title : anchor.currentDirectory);
    }
    $('group-anchor-read').classList.toggle('hidden', anchor === null || !canWorkspaceAction());
    $('group-anchor-read').textContent = anchor !== null && anchor.unreadCount > 0 ? TEXT.markRead : TEXT.markUnread;
    $('group-anchor-pin').classList.toggle('hidden', anchor === null || !canWorkspaceAction());
    $('group-anchor-pin').textContent = anchor !== null && anchor.isPinned ? TEXT.unpin : TEXT.pin;
    $('group-anchor-rename').classList.toggle('hidden', anchor === null || !canRenameWorkspace());
    $('group-anchor-close').classList.toggle('hidden', anchor === null || !canCloseWorkspace());
    $('group-sheet').classList.remove('hidden');
  }

  function closeGroupSheet() {
    $('group-sheet').classList.add('hidden');
    groupMenuId = '';
  }

  /** Where to move a workspace: one line per group it can join, or a new group starting with it. */
  function openMoveSheet(ws) {
    moveId = ws.id;
    $('move-sheet-title').textContent = ws.title !== '' ? ws.title : ws.currentDirectory;
    const list = $('move-list');
    list.textContent = '';
    for (const g of moveTargets(ws)) {
      const b = el('button', 'btn sheet-btn', g.name);
      b.type = 'button';
      b.dataset.group = g.id;
      list.appendChild(b);
    }
    $('move-sheet').classList.remove('hidden');
  }

  function closeMoveSheet() {
    $('move-sheet').classList.add('hidden');
    moveId = '';
  }

  let dialogMode = '';
  let dialogWsId = '';

  function openDialog(mode, wsId) {
    dialogMode = mode;
    dialogWsId = wsId;
    const input = $('ws-dialog-input');
    const message = $('ws-dialog-message');
    const ok = $('ws-dialog-ok');
    const title = $('ws-dialog-title');
    $('ws-dialog-error').classList.add('hidden');
    if (mode === 'create') {
      title.textContent = TEXT.newWorkspace;
      ok.textContent = TEXT.create;
      input.value = '';
      input.placeholder = TEXT.nameHint;
      input.classList.remove('hidden');
      message.classList.add('hidden');
    } else if (mode === 'rename') {
      const ws = state.workspaces.find((w) => w.id === wsId);
      title.textContent = TEXT.rename;
      ok.textContent = TEXT.ok;
      input.value = ws !== undefined ? ws.title : '';
      input.placeholder = TEXT.nameHint;
      input.classList.remove('hidden');
      message.classList.add('hidden');
    } else if (mode === 'rename-group') {
      const g = groupById(dialogGroupId);
      title.textContent = TEXT.groupRename;
      ok.textContent = TEXT.ok;
      input.value = g !== null ? g.name : '';
      input.placeholder = TEXT.nameHint;
      input.classList.remove('hidden');
      message.classList.add('hidden');
    } else if (mode === 'new-group') {
      title.textContent = TEXT.groupNew;
      ok.textContent = TEXT.create;
      input.value = '';
      input.placeholder = TEXT.groupNameHint;
      input.classList.remove('hidden');
      message.classList.add('hidden');
    } else {
      const ws = state.workspaces.find((w) => w.id === wsId);
      const g = groupById(dialogGroupId);
      if (mode === 'confirm-ungroup') {
        title.textContent = TEXT.groupUngroupTitle;
        ok.textContent = TEXT.groupUngroup;
        message.textContent = TEXT.groupUngroupMessage;
      } else if (mode === 'confirm-delete-group') {
        title.textContent = TEXT.groupDeleteTitle;
        ok.textContent = TEXT.groupDelete;
        message.textContent = TEXT.groupDeleteMessage;
      } else if (mode === 'confirm-mark-all') {
        title.textContent = TEXT.notifMarkAllTitle;
        ok.textContent = TEXT.notifMarkAll;
        message.textContent = TEXT.notifMarkAllMessage;
      } else {
        title.textContent = ws !== undefined && ws.title !== '' ? ws.title : TEXT.close;
        ok.textContent = TEXT.close;
        message.textContent = TEXT.closeConfirm;
      }
      input.classList.add('hidden');
      message.classList.remove('hidden');
    }
    $('ws-dialog').classList.remove('hidden');
    if (!input.classList.contains('hidden')) {
      input.focus();
    }
  }

  function closeDialog() {
    $('ws-dialog').classList.add('hidden');
    dialogMode = '';
    dialogWsId = '';
  }

  async function confirmDialog() {
    const input = $('ws-dialog-input');
    const title = input.value.trim();
    if (dialogMode === 'create') {
      if (title === '') {
        dialogError(TEXT.nameRequired);
        return;
      }
      closeDialog();
      await workspaceRequest('workspace.create', { title: title, working_directory: '~', focus: false });
    } else if (dialogMode === 'rename') {
      if (title === '') {
        dialogError(TEXT.nameRequired);
        return;
      }
      const wsId = dialogWsId;
      closeDialog();
      await workspaceRequest('workspace.rename', { workspace_id: wsId, title: title });
    } else if (dialogMode === 'rename-group') {
      if (title === '') {
        dialogError(TEXT.nameRequired);
        return;
      }
      const groupId = dialogGroupId;
      closeDialog();
      await workspaceRequest('workspace.group.rename', { group_id: groupId, name: title });
    } else if (dialogMode === 'new-group') {
      if (title === '') {
        dialogError(TEXT.nameRequired);
        return;
      }
      // The group starts with this one workspace, which becomes its header.
      const wsId = dialogWsId;
      closeDialog();
      await workspaceRequest('workspace.group.create', { name: title, child_workspace_ids: [wsId] });
    } else if (dialogMode === 'confirm-ungroup') {
      const groupId = dialogGroupId;
      closeDialog();
      await workspaceRequest('workspace.group.ungroup', { group_id: groupId });
    } else if (dialogMode === 'confirm-delete-group') {
      // close_workspaces has to be explicit: without it the local socket's delete only dissolves the group.
      const groupId = dialogGroupId;
      closeDialog();
      await workspaceRequest('workspace.group.delete', { group_id: groupId, close_workspaces: true });
    } else if (dialogMode === 'confirm-mark-all') {
      closeDialog();
      const res = await conn.request('notification.mark_read', { all: true });
      if (!res.ok) {
        toast(P.describeError(res));
      }
      await refreshNotifications();
    } else {
      const wsId = dialogWsId;
      closeDialog();
      if (await workspaceRequest('workspace.close', { workspace_id: wsId })) {
        if (state.opened.workspaceId === wsId) {
          state.opened = { workspaceId: '', surfaceId: '', title: '', macSurfaceId: '' };
        }
      }
    }
  }

  function dialogError(message) {
    const node = $('ws-dialog-error');
    node.textContent = message;
    node.classList.remove('hidden');
  }

  // ---------------------------------------------------------------- navigation
  function openWorkspace(ws) {
    const primary = P.primaryTerminal(ws);
    if (primary === null) {
      toast(TEXT.noTerminal);
      return;
    }
    state.opened = {
      workspaceId: ws.id,
      surfaceId: primary.surfaceId,
      title: ws.title,
      macSurfaceId: ''
    };
    // Like the official app, the Mac follows the phone; a read-only pairing leaves it alone.
    if (!ws.isSelected && !state.readOnly) {
      conn.request('workspace.select', { workspace_id: ws.id });
    }
    resetTerminal();
    showScreen('terminal');
    renderHistoryUI();
  }

  function openTerminalFor(item) {
    if (item.surfaceId === '') {
      return;
    }
    const ws = currentWorkspace();
    state.opened = {
      workspaceId: item.workspaceId,
      surfaceId: item.surfaceId,
      title: item.workspaceTitle,
      macSurfaceId: ''
    };
    resetTerminal();
    showScreen('terminal');
    if (ws === null || ws.id !== item.workspaceId) {
      workspacePoller.kick();
    }
  }

  // ---------------------------------------------------------------- actions

  async function sendText(submit) {
    const input = $('term-input');
    const text = input.value;
    if (text.length === 0 || state.opened.surfaceId === '') {
      return;
    }
    input.value = '';
    // Anything sent to the terminal brings the live screen back, so the result is seen.
    leaveHistory();
    // A single character takes the armed modifier along, as a key would:
    // Alt+b is ESC b, ⌘a goes to the start of the line. Longer text is a
    // paste and spends the modifier untouched.
    if (text.length === 1 && modifiers.current !== '') {
      const key = P.encodeKey(modifiers.current, text);
      modifiers.consume();
      renderKeyBar();
      if (key !== '') {
        await sendKey(key);
        return;
      }
    } else if (modifiers.current !== '') {
      modifiers.consume();
      renderKeyBar();
    }
    const res = await conn.request('mobile.terminal.paste', {
      surface_id: state.opened.surfaceId,
      text: text,
      submit_key: submit ? 'return' : 'none'
    });
    if (res.ok) {
      term.poller.kick();
    } else {
      toast(P.describeError(res));
    }
  }

  /** The key bar's settings sheet: which keys show, in what order. Changes apply at once. */
  function openKeysSheet() {
    renderKeysSheet();
    $('keys-sheet').classList.remove('hidden');
  }

  function closeKeysSheet() {
    $('keys-sheet').classList.add('hidden');
  }

  function renderKeysSheet() {
    const list = $('keys-list');
    list.textContent = '';
    state.keyLayout.forEach((e, i) => {
      const row = el('div', 'key-row');
      row.dataset.key = e.id;
      const name = el('span', 'key-name', TEXT.keyNames[e.id] || e.id);
      name.classList.toggle('off', !e.shown);
      row.appendChild(name);
      const left = el('button', 'key-move', '‹');
      left.type = 'button';
      left.dataset.move = '-1';
      left.disabled = i === 0;
      const right = el('button', 'key-move', '›');
      right.type = 'button';
      right.dataset.move = '1';
      right.disabled = i === state.keyLayout.length - 1;
      const toggle = el('label', 'switch key-switch');
      const box = el('input');
      box.type = 'checkbox';
      box.checked = e.shown;
      toggle.appendChild(box);
      toggle.appendChild(el('span'));
      row.appendChild(left);
      row.appendChild(right);
      row.appendChild(toggle);
      list.appendChild(row);
    });
  }

  /** A tap on the bar: a modifier is armed rather than sent; paste reads the clipboard; the rest goes out. */
  function tapKey(k) {
    if (P.isModifier(k.id)) {
      modifiers.tap(k.id, Date.now());
      renderKeyBar();
      return;
    }
    if (k.id === 'paste') {
      modifiers.clear();
      renderKeyBar();
      pasteClipboard();
      return;
    }
    const mod = modifiers.current;
    if (mod !== '') {
      const encoded = P.encodeKey(mod, k.seq);
      modifiers.consume();
      renderKeyBar();
      // The combination has no encoding: the plain key goes instead.
      sendKey(encoded === '' ? k.seq : encoded);
      return;
    }
    sendKey(k.seq);
  }

  async function sendKey(seq) {
    if (state.opened.surfaceId === '') {
      return;
    }
    leaveHistory();
    const res = await conn.request('mobile.terminal.input', {
      surface_id: state.opened.surfaceId,
      text: seq
    });
    if (res.ok) {
      term.poller.kick();
    } else {
      toast(P.describeError(res));
    }
  }

  function dropFeedItem(id) {
    state.feed = state.feed.filter((item) => item.id !== id);
    state.drafts.delete(id);
    state.expanded.delete(id);
    feedPoller.kick();
    renderHeader();
    if (state.screen === 'feed') {
      renderFeed();
    }
  }

  /**
   * A reply went through: the row leaves the pending list at once, and in
   * the timeline it reads as settled with what was sent — the Mac's own view
   * of it arrives with the next timeline refresh. A settled row stands in
   * place with its conclusion, as on the official app, rather than vanishing.
   */
  function settleFeedItem(item, kind, mode, feedback, selections) {
    const settled = Object.assign({}, item, {
      status: 'resolved',
      resolvedAt: new Date().toISOString(),
      decisionKind: kind,
      decisionMode: mode,
      decisionFeedback: feedback,
      decisionSelections: selections
    });
    state.timeline = state.timeline.map((t) => (t.id === item.id ? settled : t));
    dropFeedItem(item.id);
    timelinePoller.kick();
  }

  /** mode: a permission mode (once/always/all/bypass/deny) or a plan mode for exitPlan. */
  async function reply(item, mode, feedback) {
    // An empty feedback is not sent, since a non-nil feedback becomes a "block"
    // decision on the Mac (cmux v0.65.2.2).
    const params = { request_id: item.requestId, mode: mode };
    if (feedback) {
      params.feedback = feedback;
    }
    const isPlan = item.kind === P.FEED_KIND.EXIT_PLAN;
    const res = await conn.request(isPlan ? 'feed.exit_plan.reply' : 'feed.permission.reply', params);
    if (res.ok) {
      settleFeedItem(item, isPlan ? 'exit_plan' : 'permission', mode, feedback || '', []);
    } else {
      toast(P.describeError(res));
    }
  }

  /** Submits one string per question: the custom text, or the picked labels joined with ", " (as the Mac's own card). */
  async function submitQuestion(item) {
    const selections = P.composeQuestionSelections(item.questions, itemDrafts(item));
    if (selections === null) {
      return;
    }
    const res = await conn.request('feed.question.reply', {
      request_id: item.requestId,
      selections: selections
    });
    if (res.ok) {
      settleFeedItem(item, 'question', '', '', selections);
    } else {
      toast(P.describeError(res));
    }
  }

  function onFeedClick(ev) {
    const target = ev.target.closest('[data-act]');
    if (target === null) {
      return;
    }
    const card = target.closest('.card');
    if (card === null) {
      return;
    }
    const item = feedItemById(card.dataset.itemId);
    if (item === undefined) {
      return;
    }
    const act = target.dataset.act;
    if (act === 'custom') {
      // Focusing the field chooses the custom answer, as on the official app;
      // the typing itself arrives as input events. The card is not rebuilt
      // here: that would replace the field that was just focused.
      const qi = Number(target.dataset.q);
      if (itemDrafts(item)[qi].optionIds.indexOf(P.CUSTOM_ANSWER_ID) < 0) {
        pickOption(item, qi, P.CUSTOM_ANSWER_ID);
        untickOptions(card, item, qi);
        refreshSubmit(card, item);
        const mark = target.closest('.opt').querySelector('.mark');
        if (mark !== null) {
          mark.textContent = item.questions[qi].multiSelect ? '☑' : '●';
        }
      }
      return;
    }
    if (act === 'open') {
      openTerminalFor(item);
    } else if (act === 'expand') {
      if (state.expanded.has(item.id)) {
        state.expanded.delete(item.id);
      } else {
        state.expanded.add(item.id);
      }
      renderFeed();
    } else if (act === 'reply') {
      reply(item, target.dataset.mode);
    } else if (act === 'opt') {
      pickOption(item, Number(target.dataset.q), target.dataset.opt);
      renderFeed();
    } else if (act === 'overflow') {
      // The card's hidden row of stronger modes; state-driven so the feed
      // poller's rebuilds keep it open.
      if (state.feedOverflow.has(item.id)) {
        state.feedOverflow.delete(item.id);
      } else {
        state.feedOverflow.add(item.id);
      }
      renderFeed();
    } else if (act === 'revise') {
      // 修改意见 = manual with the typed text as feedback (a non-empty
      // feedback is the block reason on the Mac).
      const input = card.querySelector('.revise-input');
      const feedback = input !== null ? input.value.trim() : '';
      if (feedback !== '') {
        reply(item, 'manual', feedback);
      }
    } else if (act === 'submit') {
      submitQuestion(item);
    }
  }

  /** Clears the ticks of a question's options in place, without rebuilding the card. */
  function untickOptions(card, item, qi) {
    card.querySelectorAll('[data-act="opt"][data-q="' + qi + '"]').forEach((opt) => {
      opt.classList.remove('sel');
      const mark = opt.querySelector('.mark');
      if (mark !== null) {
        mark.textContent = item.questions[qi].multiSelect ? '☐' : '○';
      }
    });
    const customMark = card.querySelector('.opt-custom [data-act="custom"][data-q="' + qi + '"]');
    if (customMark !== null) {
      const mark = customMark.closest('.opt').querySelector('.mark');
      if (mark !== null) {
        mark.textContent = item.questions[qi].multiSelect ? '☐' : '○';
      }
    }
  }

  /** Enables or disables the card's submit button from the drafts, without rebuilding the card. */
  function refreshSubmit(card, item) {
    const submit = card.querySelector('[data-act="submit"]');
    if (submit !== null) {
      submit.disabled = state.readOnly || P.composeQuestionSelections(item.questions, itemDrafts(item)) === null;
    }
  }

  /**
   * Typing in a custom-answer field. The drafts change but the card is not
   * rebuilt: that would replace the field being typed in. Instead the ticks
   * and the submit button follow, in place.
   */
  function onFeedInput(ev) {
    const target = ev.target.closest('[data-act="custom"]');
    if (target === null) {
      return;
    }
    const card = target.closest('.card');
    const item = feedItemById(card !== null ? card.dataset.itemId : '');
    if (item === undefined) {
      return;
    }
    const qi = Number(target.dataset.q);
    itemDrafts(item)[qi] = { optionIds: [P.CUSTOM_ANSWER_ID], customText: target.value };
    untickOptions(card, item, qi);
    const mark = target.closest('.opt').querySelector('.mark');
    if (mark !== null) {
      mark.textContent = item.questions[qi].multiSelect ? '☑' : '●';
    }
    refreshSubmit(card, item);
  }

  /** The item's drafts, one per question and in its order, made on first use. */
  function itemDrafts(item) {
    let drafts = state.drafts.get(item.id);
    if (drafts === undefined || drafts.length !== item.questions.length) {
      drafts = item.questions.map(() => ({ optionIds: [], customText: '' }));
      state.drafts.set(item.id, drafts);
    }
    return drafts;
  }

  /** A question's draft with its option ids rebuilt; the list is replaced so the poll re-renders it. */
  function setDraftOptionIds(item, qi, optionIds) {
    const drafts = itemDrafts(item);
    const draft = drafts[qi];
    drafts[qi] = { optionIds: optionIds, customText: draft.customText };
  }

  /**
   * Picking an option, as on the Mac's own card: a custom answer is let go
   * (its text is kept for coming back), multi-select toggles, single-select
   * is exclusive and tapping the choice again takes it back.
   */
  function pickOption(item, qi, optionId) {
    const q = item.questions[qi];
    const draft = itemDrafts(item)[qi];
    let ids;
    if (optionId === P.CUSTOM_ANSWER_ID) {
      ids = [P.CUSTOM_ANSWER_ID];
    } else if (q.multiSelect) {
      ids = draft.optionIds.filter((id) => id !== P.CUSTOM_ANSWER_ID);
      const at = ids.indexOf(optionId);
      if (at >= 0) {
        ids.splice(at, 1);
      } else {
        ids.push(optionId);
      }
    } else {
      ids = draft.optionIds.length === 1 && draft.optionIds[0] === optionId ? [] : [optionId];
    }
    setDraftOptionIds(item, qi, ids);
  }

  // ---------------------------------------------------------------- pairing

  function applyPairingHash() {
    const pair = P.parseHash(location.hash);
    if (pair === null) {
      return;
    }
    state.token = pair.token;
    state.name = pair.name;
    lsSet(LS.token, pair.token);
    lsSet(LS.name, pair.name);
    // A link that asks for read-only (ro=1) overrides the remembered choice.
    if (pair.readOnly) {
      state.readOnly = true;
      lsSet(LS.readOnly, '1');
    }
    // Drop the token from the address bar and history.
    try {
      history.replaceState(null, '', location.pathname + location.search);
    } catch (e) {
      // older browsers
    }
  }

  function saveToken() {
    const token = $('pair-token').value.trim();
    const err = $('pair-error');
    if (token.length < 16) {
      err.textContent = TEXT.invalidToken;
      err.classList.remove('hidden');
      return;
    }
    err.classList.add('hidden');
    state.token = token;
    lsSet(LS.token, token);
    setReadOnly($('pair-readonly').checked, true);
    start();
  }

  function unpair() {
    if (!window.confirm(TEXT.unpair)) {
      return;
    }
    conn.disconnect();
    workspacePoller.stop();
    feedPoller.stop();
    lsSet(LS.token, '');
    lsSet(LS.name, '');
    state.token = '';
    state.name = '';
    state.workspaces = [];
    state.groups = [];
    state.sections = [];
    // The ids belong to that Mac; a new pairing starts from the Mac's states again.
    state.collapsed = new Map();
    lsSet(LS.collapsed, '');
    state.feed = [];
    state.timeline = [];
    state.timelineLoaded = false;
    state.feedUnavailable = false;
    state.host = null;
    setReadOnly(false, true);
    $('pair-readonly').checked = false;
    $('pair-token').value = '';
    showScreen('pair');
  }

  function start() {
    showScreen('list');
    conn.connect();
  }

  // ---------------------------------------------------------------- wiring

  conn.onState = (st) => {
    state.connState = st;
    if (st === 'connected') {
      workspacePoller.start(WS_IDLE_MS);
      feedPoller.start(FEED_POLL_MS);
      if (state.screen === 'feed') {
        timelinePoller.start(TIMELINE_POLL_MS);
      }
      if (state.screen === 'notifications') {
        notificationPoller.start(FEED_POLL_MS);
      } else {
        notifBadgePoller.start(5000);
      }
      refreshAll();
      refreshNotifications();
      if (state.screen === 'terminal') {
        term.poller.kick();
      }
    } else if (st === 'disconnected') {
      workspacePoller.stop();
      feedPoller.stop();
      timelinePoller.stop();
      notificationPoller.stop();
      notifBadgePoller.stop();
    }
    render();
  };

  conn.onUpstream = (up) => {
    // The first hello makes the connection ready: the refresh the socket
    // opening started bailed out (nothing is sent before the Mac's state is
    // known), so this is the moment to fetch — not a duplicate of that one.
    const becameReady = up.rpcConnected && !state.upstream.rpcConnected;
    state.upstream = up;
    if (up.hostStatus !== null) {
      const host = P.decodeHostStatus(up.hostStatus);
      if (host !== null) {
        state.host = host;
      }
    }
    // Otherwise the hello frame follows the socket opening by a few
    // milliseconds; the refresh that connection already started must not be
    // sent twice.
    if (up.rpcConnected && (becameReady || Date.now() - state.refreshedAt > 1000)) {
      workspacePoller.kick();
      feedPoller.kick();
      if (state.screen === 'terminal') {
        term.poller.kick();
      }
    }
    render();
  };

  conn.onEvent = (ev) => {
    // The event stream only signals that something changed; the lists are refetched.
    if (ev.category !== 'mobile') {
      workspacePoller.kick();
    }
    if (ev.category === 'feed' || ev.category === 'agent' || ev.category === 'notification') {
      feedPoller.kick();
      timelinePoller.kick();
    }
    if (ev.category === 'workspace' || ev.category === 'surface' || ev.name === 'surface.input_sent') {
      if (state.screen === 'terminal') {
        term.poller.kick();
      }
    }
  };

  /**
   * Draws the key bar from the layout. Called again whenever the armed
   * modifier changes, so the modifier keys light up and go dark.
   */
  function renderKeyBar() {
    const bar = $('keybar');
    bar.textContent = '';
    for (const k of P.shownKeys(state.keyLayout)) {
      const b = el('button', 'key' + (P.isModifier(k.id) ? ' mod' : '') + (k.id === 'paste' ? ' paste' : ''));
      b.type = 'button';
      b.dataset.key = k.id;
      if (P.isModifier(k.id)) {
        // Armed is a light tint; sticky (it stays on across keys) is a full fill.
        if (modifiers.current === k.id) {
          b.classList.add(modifiers.isSticky() ? 'sticky' : 'armed');
        }
        b.title = TEXT.keyNames[k.id] || k.label;
      }
      b.textContent = k.id === 'paste' ? TEXT.pasteKey : k.label;
      b.addEventListener('click', () => tapKey(k));
      bar.appendChild(b);
    }
  }

  /** The paste key: the clipboard's text goes into the terminal as a paste, without a return. */
  async function pasteClipboard() {
    if (state.opened.surfaceId === '') {
      return;
    }
    let text = '';
    try {
      if (navigator.clipboard && navigator.clipboard.readText) {
        text = await navigator.clipboard.readText();
      }
    } catch (e) {
      // The page was not allowed to read the clipboard: fall through to the toast.
      text = '';
    }
    if (text === '') {
      toast(TEXT.clipEmpty);
      return;
    }
    const res = await conn.request('mobile.terminal.paste', {
      surface_id: state.opened.surfaceId,
      text: text,
      submit_key: 'none'
    });
    if (res.ok) {
      term.poller.kick();
    } else {
      toast(P.describeError(res));
    }
  }

  const KEY_SEQUENCES = {
    ArrowUp: '\u001b[A',
    ArrowDown: '\u001b[B',
    ArrowRight: '\u001b[C',
    ArrowLeft: '\u001b[D',
    Enter: '\r',
    Escape: '\u001b',
    Tab: '\t',
    Backspace: '\u007f'
  };

  // On a hardware keyboard (desktop, or a phone with a keyboard attached),
  // keys pressed while the terminal is open go to the terminal itself, as
  // they would in a real one, unless the user is typing in the text box or
  // operating a button.
  function onTerminalKey(ev) {
    if (state.screen !== 'terminal') {
      return;
    }
    const active = document.activeElement;
    if (active !== null && (active.tagName === 'INPUT' || active.tagName === 'BUTTON' || active.tagName === 'SELECT' || active.tagName === 'TEXTAREA')) {
      return;
    }
    let seq = null;
    if (ev.ctrlKey && !ev.metaKey && !ev.altKey && (ev.key === 'c' || ev.key === 'C')) {
      seq = '\u0003';
    } else if (!ev.ctrlKey && !ev.metaKey && !ev.altKey) {
      if (Object.prototype.hasOwnProperty.call(KEY_SEQUENCES, ev.key)) {
        seq = KEY_SEQUENCES[ev.key];
      } else if (ev.key.length === 1) {
        seq = ev.key;
      }
    }
    if (seq === null) {
      return;
    }
    ev.preventDefault();
    sendKey(seq);
  }

  function wire() {
    document.addEventListener('keydown', onTerminalKey);
    $('nav-back').addEventListener('click', () => {
      // Back from a Mac surface's card returns to the terminal that was being watched.
      if (state.screen === 'terminal' && state.opened.macSurfaceId !== '') {
        state.opened.macSurfaceId = '';
        renderScreen();
        term.poller.kick();
        return;
      }
      showScreen('list');
    });
    $('nav-refresh').addEventListener('click', () => refreshAll());
    $('nav-feed').addEventListener('click', () => showScreen('feed'));
    // Tapping the badge switches between watching and acting; the request path enforces it.
    $('nav-ro').addEventListener('click', () => setReadOnly(!state.readOnly));
    $('pair-readonly').addEventListener('change', (ev) => setReadOnly(ev.target.checked, true));
    $('unpair').addEventListener('click', unpair);
    $('pair-save').addEventListener('click', saveToken);
    $('pair-token').addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter') {
        saveToken();
      }
    });
    $('workspace-list').addEventListener('click', (ev) => {
      const toggle = ev.target.closest('.g-toggle');
      if (toggle !== null) {
        const head = toggle.closest('.group');
        toggleGroup(head === null ? '' : head.dataset.groupId);
        return;
      }
      const menu = ev.target.closest('.ws-menu');
      if (menu !== null) {
        const menuRow = menu.closest('.ws');
        if (menuRow.classList.contains('group')) {
          const g = groupById(menuRow.dataset.groupId);
          if (g !== null) {
            openGroupSheet(g);
          }
          return;
        }
        const target = state.workspaces.find((w) => w.id === menuRow.dataset.wsId);
        if (target !== undefined) {
          openSheet(target);
        }
        return;
      }
      const row = ev.target.closest('.ws');
      if (row === null) {
        return;
      }
      if (row.classList.contains('group')) {
        // The header stands for the anchor, listed or not.
        const section = state.sections.find((s) => s.kind === P.SECTION_GROUP && s.group !== null && s.group.id === row.dataset.groupId);
        if (section !== undefined) {
          openWorkspace(section.ws);
        }
        return;
      }
      const ws = state.workspaces.find((w) => w.id === row.dataset.wsId);
      if (ws !== undefined) {
        openWorkspace(ws);
      }
    });
    // A group header is a div, not a button, so the keyboard needs this for it.
    $('workspace-list').addEventListener('keydown', (ev) => {
      if (ev.key !== 'Enter' && ev.key !== ' ') {
        return;
      }
      const head = ev.target.closest('.group');
      if (head === null) {
        return;
      }
      ev.preventDefault();
      const section = state.sections.find((s) => s.kind === P.SECTION_GROUP && s.group !== null && s.group.id === head.dataset.groupId);
      if (section !== undefined) {
        openWorkspace(section.ws);
      }
    });
    $('ws-new').addEventListener('click', () => openDialog('create', ''));
    // Search and filter: the query narrows as it is typed; "unread" toggles.
    $('ws-query').addEventListener('input', (ev) => {
      state.query = ev.target.value;
      rebuildSections();
      renderWorkspaces();
    });
    $('ws-unread').addEventListener('click', () => {
      state.unreadOnly = !state.unreadOnly;
      rebuildSections();
      renderWorkspaces();
    });
    $('ws-show-all').addEventListener('click', () => {
      state.unreadOnly = false;
      rebuildSections();
      renderWorkspaces();
    });
    $('ws-sheet-cancel').addEventListener('click', closeSheet);
    $('ws-sheet').addEventListener('click', (ev) => {
      if (ev.target === $('ws-sheet')) {
        closeSheet();
      }
    });
    $('ws-pin').addEventListener('click', async () => {
      const ws = sheetWorkspace();
      closeSheet();
      if (ws === null) {
        return;
      }
      await workspaceRequest('workspace.action', { workspace_id: ws.id, action: ws.isPinned ? 'unpin' : 'pin' });
    });
    $('ws-set-anchor').addEventListener('click', () => {
      const ws = sheetWorkspace();
      closeSheet();
      const group = ws !== null ? groupOf(ws) : null;
      if (ws !== null && group !== null) {
        workspaceRequest('workspace.group.set_anchor', { group_id: group.id, workspace_id: ws.id });
      }
    });
    $('ws-ungroup').addEventListener('click', () => {
      const ws = sheetWorkspace();
      closeSheet();
      if (ws !== null) {
        workspaceRequest('workspace.group.remove', { workspace_id: ws.id });
      }
    });
    $('ws-move').addEventListener('click', () => {
      const ws = sheetWorkspace();
      closeSheet();
      if (ws !== null) {
        openMoveSheet(ws);
      }
    });
    $('ws-rename').addEventListener('click', () => {
      const ws = sheetWorkspace();
      closeSheet();
      if (ws !== null) {
        openDialog('rename', ws.id);
      }
    });
    // The group's menu.
    const groupSheetG = () => groupById(groupMenuId);
    const groupAnchor = () => {
      const g = groupSheetG();
      return g === null ? null : state.workspaces.find((w) => w.id === g.anchorWorkspaceId) || null;
    };
    $('group-sheet-cancel').addEventListener('click', closeGroupSheet);
    $('group-sheet').addEventListener('click', (ev) => {
      if (ev.target === $('group-sheet')) {
        closeGroupSheet();
      }
    });
    $('group-pin').addEventListener('click', () => {
      const g = groupSheetG();
      closeGroupSheet();
      if (g !== null) {
        workspaceRequest(g.isPinned ? 'workspace.group.unpin' : 'workspace.group.pin', { group_id: g.id });
      }
    });
    $('group-rename').addEventListener('click', () => {
      dialogGroupId = groupMenuId;
      closeGroupSheet();
      openDialog('rename-group', '');
    });
    $('group-new-ws').addEventListener('click', () => {
      const g = groupSheetG();
      closeGroupSheet();
      if (g !== null) {
        workspaceRequest('workspace.group.new_workspace', { group_id: g.id });
      }
    });
    $('group-ungroup').addEventListener('click', () => {
      dialogGroupId = groupMenuId;
      closeGroupSheet();
      openDialog('confirm-ungroup', '');
    });
    $('group-delete').addEventListener('click', () => {
      dialogGroupId = groupMenuId;
      closeGroupSheet();
      openDialog('confirm-delete-group', '');
    });
    $('group-anchor-read').addEventListener('click', () => {
      const a = groupAnchor();
      closeGroupSheet();
      if (a !== null) {
        workspaceRequest('workspace.action', { workspace_id: a.id, action: a.unreadCount > 0 ? 'mark_read' : 'mark_unread' });
      }
    });
    $('group-anchor-pin').addEventListener('click', () => {
      const a = groupAnchor();
      closeGroupSheet();
      if (a !== null) {
        workspaceRequest('workspace.action', { workspace_id: a.id, action: a.isPinned ? 'unpin' : 'pin' });
      }
    });
    $('group-anchor-rename').addEventListener('click', () => {
      const a = groupAnchor();
      closeGroupSheet();
      if (a !== null) {
        openDialog('rename', a.id);
      }
    });
    $('group-anchor-close').addEventListener('click', () => {
      const a = groupAnchor();
      closeGroupSheet();
      if (a !== null) {
        openDialog('confirm-close', a.id);
      }
    });
    // Where to move a workspace.
    $('move-cancel').addEventListener('click', closeMoveSheet);
    $('move-sheet').addEventListener('click', (ev) => {
      if (ev.target === $('move-sheet')) {
        closeMoveSheet();
      }
    });
    $('move-list').addEventListener('click', (ev) => {
      const b = ev.target.closest('[data-group]');
      if (b === null) {
        return;
      }
      const wsId = moveId;
      closeMoveSheet();
      workspaceRequest('workspace.group.add', { group_id: b.dataset.group, workspace_id: wsId });
    });
    $('move-new').addEventListener('click', () => {
      const wsId = moveId;
      closeMoveSheet();
      openDialog('new-group', wsId);
    });
    $('ws-close').addEventListener('click', () => {
      const ws = sheetWorkspace();
      closeSheet();
      if (ws !== null) {
        openDialog('confirm-close', ws.id);
      }
    });
    $('ws-dialog-cancel').addEventListener('click', closeDialog);
    $('ws-dialog').addEventListener('click', (ev) => {
      if (ev.target === $('ws-dialog')) {
        closeDialog();
      }
    });
    $('ws-dialog-ok').addEventListener('click', confirmDialog);
    $('ws-dialog-input').addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter') {
        ev.preventDefault();
        confirmDialog();
      }
    });
    $('feed-pending').addEventListener('click', () => {
      state.pendingOnly = !state.pendingOnly;
      renderFeed();
    });
    $('feed-retry').addEventListener('click', () => showTimeline(true));
    $('feed-list').addEventListener('click', onFeedClick);
    // Typing in a custom-answer field is an input event, not a click.
    $('feed-list').addEventListener('input', onFeedInput);
    $('btn-send').addEventListener('click', () => sendText(true));
    $('btn-paste').addEventListener('click', () => sendText(false));
    $('term-input').addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter') {
        ev.preventDefault();
        sendText(true);
      }
    });
    $('font-minus').addEventListener('click', () => stepFont(-1));
    $('font-plus').addEventListener('click', () => stepFont(1));
    $('font-reset').addEventListener('click', resetFont);
    $('fit-toggle').addEventListener('change', (ev) => {
      state.fitWidth = ev.target.checked;
      lsSet(LS.fit, state.fitWidth ? '1' : '0');
      relayoutTerminal();
    });
    $('phone-toggle').addEventListener('change', (ev) => {
      const wanted = ev.target.checked;
      setPhoneWidth(wanted);
      if (wanted && !state.phoneWidth) {
        toast('这个 cmux 不支持按手机宽度显示，需要 0.65 或更新版本');
      }
    });
    // Reaching the top of the screen continues into its history; scrolling tells whether the user is back at the end.
    $('term-scroll').addEventListener('scroll', () => {
      const view = $('term-scroll');
      // The top of scrollable content (a grid shorter than the view has no top to reach),
      // reached by the user rather than by the picture settling.
      const scrollable = view.scrollHeight > view.clientHeight + term.cellH;
      if (scrollable && view.scrollTop <= 0 && !term.historyLoading && Date.now() >= term.historySettleUntil && state.screen === 'terminal') {
        fetchHistory();
      }
      onTermScroll();
    });
    $('term-history').addEventListener('click', () => fetchHistory());
    $('term-bottom').addEventListener('click', () => leaveHistory());
    $('term-pick').addEventListener('click', openTermSheet);
    $('term-sheet-cancel').addEventListener('click', closeTermSheet);
    $('term-sheet').addEventListener('click', (ev) => {
      if (ev.target === $('term-sheet')) {
        closeTermSheet();
      }
    });
    $('term-new').addEventListener('click', async () => {
      closeTermSheet();
      await newTerminal();
    });
    $('term-text').addEventListener('click', async () => {
      closeTermSheet();
      await openTextDialog();
    });
    $('term-keys').addEventListener('click', () => {
      closeTermSheet();
      openKeysSheet();
    });
    // The key settings: every key on a row with arrows and a switch.
    $('keys-list').addEventListener('click', (ev) => {
      const row = ev.target.closest('[data-key]');
      if (row === null) {
        return;
      }
      const id = row.dataset.key;
      const layout = state.keyLayout;
      const at = layout.findIndex((e) => e.id === id);
      if (at < 0) {
        return;
      }
      if (ev.target.closest('[data-move]')) {
        const to = at + Number(ev.target.closest('[data-move]').dataset.move);
        if (to >= 0 && to < layout.length) {
          const moved = layout[at];
          layout[at] = layout[to];
          layout[to] = moved;
        }
      } else {
        layout[at] = { id: id, shown: !layout[at].shown };
      }
      state.keyLayout = P.resolveKeyLayout(layout);
      saveKeyLayout(state.keyLayout);
      renderKeyBar();
      renderKeysSheet();
    });
    $('keys-reset').addEventListener('click', () => {
      state.keyLayout = P.defaultKeyLayout();
      saveKeyLayout(state.keyLayout);
      renderKeyBar();
      renderKeysSheet();
    });
    $('keys-close').addEventListener('click', closeKeysSheet);
    $('text-copy').addEventListener('click', copyAllText);
    $('text-done').addEventListener('click', () => {
      $('text-dialog').classList.add('hidden');
    });
    $('mac-open').addEventListener('click', openOnMac);
    $('mac-back').addEventListener('click', () => {
      state.opened.macSurfaceId = '';
      renderScreen();
      term.poller.kick();
    });
    // The todo surface's checklist; every mutation is followed by a fresh list.
    $('todo-add').addEventListener('click', () => {
      const input = $('todo-input');
      const text = input.value.trim();
      if (text === '') {
        toast(TEXT.todoAddEmpty);
        return;
      }
      input.value = '';
      todoRequest('workspace.todo.add', { workspace_id: state.opened.workspaceId, text: text });
    });
    $('todo-input').addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter') {
        $('todo-add').click();
      }
    });
    $('todo-status').addEventListener('click', openTodoStatusMenu);
    $('todo-status-cancel').addEventListener('click', () => $('todo-status-sheet').classList.add('hidden'));
    $('todo-status-sheet').addEventListener('click', (ev) => {
      if (ev.target === $('todo-status-sheet')) {
        $('todo-status-sheet').classList.add('hidden');
      }
    });
    $('todo-open').addEventListener('click', openOnMac);
    // The notifications page.
    $('nav-notifications').addEventListener('click', () => showScreen('notifications'));
    $('notif-unread').addEventListener('click', () => {
      state.notifUnreadOnly = !state.notifUnreadOnly;
      renderNotifications();
    });
    $('notif-mark-all').addEventListener('click', () => openDialog('confirm-mark-all', ''));
    $('notif-clear-read').addEventListener('click', async () => {
      const res = await conn.request('notification.dismiss', { all_read: true });
      if (!res.ok) {
        toast(P.describeError(res));
      }
      await refreshNotifications();
    });
    $('alt-notice').addEventListener('click', () => {
      $('alt-dialog').classList.remove('hidden');
    });
    $('alt-ok').addEventListener('click', () => {
      $('alt-dialog').classList.add('hidden');
    });
    $('alt-dismiss').addEventListener('click', () => {
      state.altNoticeDismissed = true;
      lsSet(LS.altNotice, '1');
      $('alt-dialog').classList.add('hidden');
      renderAltNotice(term.onAltScreen);
    });

    // Pause networking while the page is hidden; resume when it comes back.
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) {
        conn.disconnect();
      } else if (state.token !== '') {
        conn.connect();
      }
    });
    window.addEventListener('pagehide', () => conn.disconnect());

    if (typeof ResizeObserver !== 'undefined') {
      new ResizeObserver(() => {
        if (state.screen !== 'terminal' || term.model.isEmpty()) {
          return;
        }
        if (state.fitWidth) {
          relayoutTerminal();
        } else if (state.phoneWidth) {
          // The view changed shape, so the reported grid should follow it.
          term.poller.kick();
        }
      }).observe($('term-scroll'));
    }
  }

  function init() {
    renderKeyBar();
    wire();
    $('fit-toggle').checked = state.fitWidth;
    $('phone-toggle').checked = state.phoneWidth;
    $('pair-readonly').checked = state.readOnly;
    applyPairingHash();
    $('pair-readonly').checked = state.readOnly;
    if (state.token !== '') {
      start();
    } else {
      showScreen('pair');
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
  // Scanning a pairing code while this page is already open only changes the
  // fragment (no reload): pair then and there.
  window.addEventListener('hashchange', () => {
    if (P.parseHash(location.hash) !== null) {
      applyPairingHash();
      start();
    }
  });
})();
