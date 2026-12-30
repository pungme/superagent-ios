import Foundation

/// What is put into an app's page before any script of its own.
enum AppPageScripts {
    /// In every frame. The engine has WebRTC off already (Lockdown Mode); this is the second hand on it, and takes away what
    /// would hand something to another app: the share sheet, the clipboard on a press, printing. As the Mac's user-app-lock.ts.
    static let takeOut = """
    (() => {
      for (const k of Object.getOwnPropertyNames(window)) if (/^(webkit)?RTC|^queryLocalFonts$|^WebTransport$/.test(k)) delete window[k]
      const fixed = (on, k, value) => { try { Object.defineProperty(on, k, { value, configurable: false, writable: false }) } catch {} }
      fixed(window, 'print', () => undefined)
      for (const k of ['share', 'canShare', 'clipboard', 'mediaDevices', 'geolocation', 'credentials', 'serviceWorker'])
        if (k in Navigator.prototype || k in navigator) fixed(Navigator.prototype, k, undefined)
      const { apply } = Reflect, text = String, lower = String.prototype.toLowerCase, was = Document.prototype.execCommand
      fixed(Document.prototype, 'execCommand', function (name, ui, v) {
        const k = text(name), c = apply(lower, k, [])
        if (c === 'copy' || c === 'cut' || c === 'paste' || c === 'print') return false
        return apply(was, this, [k, ui, v])
      })
    })()
    """

    /// In the page alone: `superagent.data`, the same four calls as on the Mac (preload/user-app.ts), counted the same way
    /// (shared/user-app-data.ts), and localStorage in the same store. All it can do is hand over changed entries.
    static func bridge(entries: Entries, start number: Int) -> String {
        // JSON is a script's own notation; U+2028 and U+2029 are allowed in it since 2019.
        let start = (try? JSONEncoder().encode(entries.pairs)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return "(() => {\nconst start = \(start), number = \(number)\n\(body)\n})()"
    }

    private static let body = """
    const port = webkit.messageHandlers.saApp, post = port.postMessage.bind(port), toText = JSON.stringify
    const LIMIT = \(AppLimits.dataBytes), KEYS = \(AppLimits.dataKeys), LONG = \(AppLimits.keyLength)
    const enc = new TextEncoder(), size = (k, v) => enc.encode(k).length + enc.encode(v).length + 8
    const { apply } = Reflect, toWhole = String.prototype.toWellFormed
    // Half an emoji (JavaScript cuts them in two without a word) is no text to anybody else.
    const whole = (s) => apply(toWhole, s, [])
    // dirty: a changed entry, and what was there when it was last handed over.
    const kept = new Map(start), dirty = new Map()
    let bytes = 2, timer = null, leaving = false
    for (const [k, v] of kept) bytes += size(k, v)
    const flush = () => {
      clearTimeout(timer); timer = null
      if (!dirty.size) return
      const out = [...dirty].map(([k, was]) => [k, kept.get(k) ?? null, was])
      dirty.clear()
      post(toText({ start: number, rows: out }))
    }
    const soon = (k, was) => { if (!dirty.has(k)) dirty.set(k, was ?? null); if (leaving) flush(); else timer ??= setTimeout(flush, 200) }
    const put = (name, text) => {
      const k = whole(name), v = whole(text)
      if (!k || k.length > LONG) throw new Error('A key is 1 to 300 characters')
      const old = kept.get(k)
      if (old === v) return
      const next = bytes - (old === undefined ? 0 : size(k, old)) + size(k, v)
      if (next > LIMIT) throw new Error('This app is full: it can keep 5 MB')
      if (old === undefined && kept.size >= KEYS) throw new Error('This app is full: it can keep ' + KEYS + ' entries')
      bytes = next; kept.set(k, v); soon(k, old)
    }
    const drop = (name) => {
      const k = whole(name), old = kept.get(k)
      if (old === undefined) return
      bytes -= size(k, old); kept.delete(k); soon(k, old)
    }
    // What the page itself still puts away as it goes is sent at once: there is no later.
    post(toText({ start: number, opened: true, rows: [] }))
    addEventListener('pagehide', (e) => { leaving ||= e.isTrusted; flush() })
    // Gone back to: WebKit shows the page as it was, with the entries it had then. It starts again from what there is now.
    addEventListener('pageshow', (e) => { if (e.isTrusted && e.persisted) location.reload() })
    document.addEventListener('visibilitychange', () => document.hidden && flush())
    const names = (p) => [...kept.keys()].filter((k) => k.startsWith(p)).map((k) => k.slice(p.length))
    const fixed = (on, k, value) => Object.defineProperty(on, k, { value, configurable: false, writable: false })
    fixed(window, 'superagent', Object.freeze({ data: Object.freeze({
      get: (key, fallback) => { const v = kept.get(whole('d:' + String(key))); return v === undefined ? fallback : JSON.parse(v) },
      set: (key, value) => { const v = toText(value); v === undefined ? drop('d:' + String(key)) : put('d:' + String(key), v) },
      remove: (key) => drop('d:' + String(key)),
      keys: () => names('d:')
    }) }))
    fixed(window, '__saHandOver', flush)
    // The app is closed: this view ends without the browser's own goodbye, so the page is told here, while it is still heard.
    fixed(window, '__saLeave', () => {
      try {
        leaving = true
        dispatchEvent(new PageTransitionEvent('pagehide'))
        for (const [k, value] of [['hidden', true], ['visibilityState', 'hidden']]) Object.defineProperty(document, k, { value, configurable: true })
        document.dispatchEvent(new Event('visibilitychange'))
        dispatchEvent(new Event('unload'))
      } finally { flush() }
    })
    const read = (k) => kept.get(whole('l:' + k)) ?? null
    const api = {
      getItem: (k) => read(String(k)), setItem: (k, v) => put('l:' + String(k), String(v)), removeItem: (k) => drop('l:' + String(k)),
      clear: () => names('l:').forEach((k) => drop('l:' + k)), key: (n) => names('l:')[n] ?? null
    }
    fixed(window, 'localStorage', new Proxy(api, {
      get: (t, k) => k === 'length' ? names('l:').length : typeof k === 'symbol' ? undefined : Object.hasOwn(t, k) ? t[k] : (read(k) ?? undefined),
      set: (_t, k, v) => { put('l:' + String(k), String(v)); return true },
      deleteProperty: (_t, k) => { drop('l:' + String(k)); return true },
      has: (t, k) => Object.hasOwn(t, k) || read(String(k)) !== null,
      ownKeys: () => names('l:'),
      getOwnPropertyDescriptor: (_t, k) => {
        const v = read(String(k)); return v === null ? undefined : { value: v, writable: true, enumerable: true, configurable: true }
      }
    }))
    """

    /// These pages are made for a Mac's window. As wide as this screen; no zoom when a finger goes into a field (iOS does that
    /// under 16 px, and stays zoomed), pinching still works; and iOS's own date fields as wide as they are asked to be.
    static let fit = """
    const v = document.querySelector('meta[name=viewport]') || document.head.appendChild(Object.assign(document.createElement('meta'), { name: 'viewport' }))
    v.content = (v.content || 'width=device-width, initial-scale=1').replace(/,?\\s*(maximum-scale|user-scalable)\\s*=[^,]*/g, '') + ', maximum-scale=1'
    const dates = ['date', 'time', 'month', 'week', 'datetime-local'].map((t) => 'input[type=' + t + ']').join()
    document.head.prepend(Object.assign(document.createElement('style'), { textContent:
      ':is(' + dates + '){-webkit-appearance:none;appearance:none;display:inline-flex!important;align-items:center;min-width:0;max-width:100%}' +
      '::-webkit-date-and-time-value{text-align:start;margin:0}' }))
    """

    /// Whether the page is made for the dark, as the Mac asks it (user-app-view.ts): it says so, has rules for it, or its words
    /// are light. If not known, its style files, which a page without an origin cannot read itself. In a world of our own.
    static let saysDark = #"""
    const says = (t) => /\bdark\b/i.test(t), query = (t) => /prefers-color-scheme\s*:\s*dark/i.test(t ?? '')
    const has = (rules) => [...rules].some((r) => query(r.media?.mediaText) || (r.cssRules && has(r.cssRules)) || (r.styleSheet && within(r.styleSheet)))
    const files = [...document.querySelectorAll('link[rel~="stylesheet" i]')].map((l) => l.href)
    const within = (sheet) => { try { return query(sheet.media.mediaText) || has(sheet.cssRules) } catch { files.push(sheet.href); return false } }
    const c = document.body && getComputedStyle(document.body).color.match(/^rgba?\((\d+), (\d+), (\d+)/)
    return says(getComputedStyle(document.documentElement).colorScheme) ||
      [...document.querySelectorAll('meta[name="color-scheme" i]')].some((m) => says(m.content)) ||
      [...document.styleSheets, ...document.adoptedStyleSheets].some(within) ||
      !!c && 0.3 * c[1] + 0.6 * c[2] + 0.1 * c[3] > 140 || files.slice(0, 50).map(String)
    """#
    static func hasDarkRule(_ css: String) -> Bool { css.range(of: #"prefers-color-scheme\s*:\s*dark"#, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Asked in a world of our own, so the page cannot answer for itself.
    static let typing = """
    const e = document.activeElement
    if (e && (/^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName) || e.isContentEditable) && !/^(button|submit|checkbox|radio)$/.test(e.type || '')) return true
    return [...document.querySelectorAll('textarea, input:not([type]), input[type=text], input[type=search], input[type=number]')]
      .some((x) => x.value && x.value !== x.defaultValue && x.offsetParent)
    """
}
