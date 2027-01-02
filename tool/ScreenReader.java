import android.app.UiAutomation;
import android.graphics.Rect;
import android.os.HandlerThread;
import android.os.Looper;
import android.view.accessibility.AccessibilityNodeInfo;

/**
 * Prints what is on the screen as XML. Android's own "uiautomator dump" waits
 * for the screen to stand still, which it never does while a book plays.
 */
public class ScreenReader {
  public static void main(String[] args) throws Exception {
    Looper.prepareMainLooper();
    HandlerThread thread = new HandlerThread("reader");
    thread.start();
    Class<?> connection = Class.forName("android.app.UiAutomationConnection");
    UiAutomation ui =
        (UiAutomation)
            UiAutomation.class
                .getDeclaredConstructor(
                    Looper.class, Class.forName("android.app.IUiAutomationConnection"))
                .newInstance(thread.getLooper(), connection.getDeclaredConstructor().newInstance());
    UiAutomation.class.getDeclaredMethod("connect").invoke(ui);
    AccessibilityNodeInfo root = null;
    for (int i = 0; i < 40 && root == null; i++) {
      root = ui.getRootInActiveWindow();
      if (root == null) Thread.sleep(100);
    }
    StringBuilder out = new StringBuilder("<?xml version='1.0'?><screen>");
    if (root != null) print(root, out);
    System.out.println(out.append("</screen>"));
    System.out.flush();
    System.exit(0);
  }

  private static void print(AccessibilityNodeInfo n, StringBuilder out) {
    if (!n.isVisibleToUser()) return;
    Rect r = new Rect();
    n.getBoundsInScreen(r);
    out.append("<node");
    attribute(out, "text", n.getText());
    attribute(out, "content-desc", n.getContentDescription());
    attribute(out, "hint", n.getHintText());
    attribute(out, "class", n.getClassName());
    attribute(out, "clickable", "" + n.isClickable());
    attribute(out, "bounds", "[" + r.left + "," + r.top + "][" + r.right + "," + r.bottom + "]");
    out.append("/>");
    for (int i = 0; i < n.getChildCount(); i++) {
      AccessibilityNodeInfo c = n.getChild(i);
      if (c != null) print(c, out);
    }
  }

  private static void attribute(StringBuilder out, String name, CharSequence value) {
    out.append(' ').append(name).append("=\"");
    String s = value == null ? "" : value.toString();
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c < 32 || c > 126 || "&<>\"".indexOf(c) >= 0) out.append("&#").append(c < 32 ? 32 : (int) c).append(';');
      else out.append(c);
    }
    out.append('"');
  }
}
