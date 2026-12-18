import Foundation

/// In Cra's isolated world, in the main frame only. Never read a form value back into the browser.
/// A navigation drops the world's reference. A replacement input, even at the same URL, cannot use it.
enum VerificationField {
    private static let focused = """
    const field = () => {
      if (window !== top || location.protocol !== 'https:' || document.hidden) return null;
      let el = document.activeElement;
      while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement;
      if (!(el instanceof HTMLInputElement) || !['text','tel','number'].includes(el.type) ||
          el.readOnly || el.matches(':disabled') || el.value || !el.getClientRects().length ||
          !el.checkVisibility({checkOpacity: true, checkVisibilityCSS: true}) ||
          !el.autocomplete.toLowerCase().split(/\\s+/).includes('one-time-code')) return null;
      return el;
    };
    """

    /// Wait without polling. A later installation retires the previous listener.
    static func observe(initial: Bool) -> String {
        """
        (() => {
          \(focused)
          window.__craCancelCodeWatch?.();
          return new Promise(resolve => {
            const finish = value => {
              removeEventListener('focusin', check, true);
              delete window.__craCancelCodeWatch;
              resolve(value);
            };
            const check = () => { if (document.hasFocus() && field()) finish(location.href); };
            window.__craCancelCodeWatch = () => finish('');
            addEventListener('focusin', check, true);
            \(initial ? "check();" : "")
          });
        })()
        """
    }

    static func prepare(_ token: UUID) -> String {
        """
        (() => {
          \(focused)
          const el = field();
          if (!el || !document.hasFocus()) return '';
          window.__craCodeTarget = { token: '\(token)', input: new WeakRef(el), url: location.href };
          return location.href;
        })()
        """
    }

    static func fill(_ token: UUID, code: String) -> String {
        let literal = String(decoding: try! JSONEncoder().encode(code), as: UTF8.self)
        return """
        (() => {
          \(focused)
          const target = window.__craCodeTarget;
          if (target?.token !== '\(token)') return '';
          delete window.__craCodeTarget;
          const el = field();
          if (!el || target.url !== location.href || target.input.deref() !== el) return '';
          const code = \(literal);
          if (el.maxLength > 0 && code.length > el.maxLength) return '';
          el.value = code;
          el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
          return 'filled';
        })()
        """
    }
}
