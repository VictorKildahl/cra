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
}
