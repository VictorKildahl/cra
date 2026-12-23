import Foundation

/// Whether an agent's input target shows on the page (page_type, page_fill, page_click and page_press by ref or
/// selector): the JavaScript `visible(n)` that the target checks run in the page before any input is sent.
public enum MCPTargetVisibility {
    /// Defines `visible(n)`. Only the target's own visibility counts: it is inherited, and a descendant can set
    /// `visible` inside a `hidden` block (Gmail's compose window, #1717). Opacity multiplies down the tree, so an
    /// ancestor at 0 hides the target. A target with no box (display: none) is caught by its hit area, not here.
    public static let script = """
          const visible = n => {
            if (getComputedStyle(n).visibility !== 'visible') return false;
            for (let a = n; a; a = a.parentElement || (a.getRootNode() instanceof ShadowRoot ? a.getRootNode().host : null)) {
              if (Number(getComputedStyle(a).opacity) === 0) return false;
            }
            return true;
          };
    """

    /// Defines `labelProxy(n)`: returns the first visible, enabled `<label>` for a radio or checkbox input, or null.
    public static let labelProxyScript = """
          const labelProxy = n => {
            if (!n || n.tagName !== 'INPUT' || !['radio', 'checkbox'].includes((n.type || '').toLowerCase())) return null;
            const labels = Array.from(n.labels || []);
            const ancestor = typeof n.closest === 'function' ? n.closest('label') : null;
            if (ancestor && !labels.includes(ancestor)) labels.push(ancestor);
            return labels.find(l => l.isConnected && !disabled(l) && visible(l)) || null;
          };
    """

    /// Defines `shadowRoots(n)` and `deepActive(roots)` so ref-resolved targets inside closed shadow roots keep
    /// their ancestor host-to-root map for hit-testing and activeElement checks.
    public static let shadowTreeScript = """
          const shadowRoots = n => {
            const map = new Map();
            for (let r = n && typeof n.getRootNode === 'function' ? n.getRootNode() : null;
                 r instanceof ShadowRoot && r.host && !map.has(r.host);
                 r = typeof r.host.getRootNode === 'function' ? r.host.getRootNode() : null) {
              map.set(r.host, r);
            }
            return map;
          };
          const deepActive = roots => {
            let a = document.activeElement;
            const visited = new Set();
            while (a) {
              const sr = a.shadowRoot || (roots && roots.get(a));
              if (!sr || visited.has(sr) || !sr.activeElement) break;
              visited.add(sr);
              a = sr.activeElement;
            }
            return a;
          };
    """

    /// Defines `hitPoint(n, allowLabels)` (requires `shadowTreeScript`): descends from `document.elementFromPoint`
    /// through open shadow roots and the target's ancestor shadow-root chain so outer or sibling overlays still
    /// report covered while closed-shadow targets and their slotted content resolve.
    public static let hitPointScript = """
          const hitPoint = (n, allowLabels = false) => {
            const rects = Array.from(n.getClientRects()).map(r => ({left:Math.max(0,r.left),top:Math.max(0,r.top),right:Math.min(innerWidth,r.right),bottom:Math.min(innerHeight,r.bottom)}));
            const r = rects.filter(r => r.right > r.left && r.bottom > r.top).sort((a,b) => (b.right-b.left)*(b.bottom-b.top)-(a.right-a.left)*(a.bottom-a.top))[0];
            if (!r) return null;
            const x = (r.left+r.right)/2, y = (r.top+r.bottom)/2;
            const roots = shadowRoots(n);
            let top = document.elementFromPoint(x, y);
            const visited = new Set();
            while (top) {
              const sr = top.shadowRoot || roots.get(top);
              if (!sr || visited.has(sr)) break;
              visited.add(sr);
              const outside = el => el && typeof el.getRootNode === 'function' && el.getRootNode() !== sr;
              let inner = sr.elementFromPoint(x, y);
              if ((inner === top || outside(inner)) && typeof sr.elementsFromPoint === 'function') inner = sr.elementsFromPoint(x, y)[0];
              if (!inner || inner === top || outside(inner)) break;
              top = inner;
            }
            const labels = allowLabels && n.labels ? Array.from(n.labels) : [];
            const slotted = new Set();
            const addSlots = el => {
              const slots = el.tagName === 'SLOT' ? [el] : (typeof el.querySelectorAll === 'function' ? el.querySelectorAll('slot') : []);
              for (const s of slots) if (typeof s.assignedElements === 'function') for (const a of s.assignedElements({flatten: true})) slotted.add(a);
            };
            addSlots(n);
            for (const l of labels) addSlots(l);
            for (let p = top; p; p = p.parentNode || p.host) if (p === n || labels.includes(p) || slotted.has(p)) return {x, y, covered: false};
            return {x, y, covered: true};
          };
    """
}
