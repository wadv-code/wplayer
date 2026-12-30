import java.awt.Color;
import java.awt.Graphics2D;
import java.awt.LinearGradientPaint;
import java.awt.Paint;
import java.awt.RenderingHints;
import java.awt.geom.AffineTransform;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Path2D;
import java.awt.geom.Rectangle2D;
import java.awt.image.BufferedImage;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import javax.imageio.ImageIO;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.Node;
import org.w3c.dom.NodeList;

/**
 * Preview renderer for Android VectorDrawable XML (used to verify the adaptive-icon
 * foreground / monochrome vectors without a device).
 *
 * It parses pathData with the Android Studio Vector Drawable parser
 * (com.android.ide.common.vectordrawable.PathParser from com.android.tools:sdk-common,
 * which implements the same PathData verbs as AOSP's PathParser) and draws the
 * resulting nodes 1:1 like android.graphics.Path in libs/hwui/VectorDrawableUtils.cpp.
 * Only absolute M/L/C/Q/Z are accepted: arcs (A/a) are rejected on purpose because
 * Android's VectorDrawable arc flags are inverted relative to SVG, which is exactly
 * what broke the previous hand-written icon.
 *
 * Build (needs JDK 17 + build-tools; the sdk-common jar ships with AGP 9 in the Gradle cache):
 *   javac -cp sdk-common-31.13.1.jar -d out tool/AndroidVectorPreview.java
 *   java -cp out;sdk-common-31.13.1.jar AndroidVectorPreview fg.xml out.png 648 bg+safe
 *
 * Usage: AndroidVectorPreview <vector.xml> <out.png> [size] [bg|safe|bg+safe]
 */
public class AndroidVectorPreview {
    static String attr(Element e, String name) {
        String v = null;
        org.w3c.dom.NamedNodeMap m = e.getAttributes();
        if (m != null) {
            for (int i = 0; i < m.getLength(); i++) {
                Node at = m.item(i);
                String an = at.getNodeName();
                if (an.equals("android:" + name) || an.endsWith(":" + name)) v = at.getNodeValue();
            }
        }
        return v;
    }

    static float num(Element e, String a, float d) {
        String v = attr(e, a);
        if (v == null || v.isEmpty()) return d;
        return Float.parseFloat(v.replace("dp", "").trim());
    }

    static int color(Element e, String a, int d) {
        String v = attr(e, a);
        if (v == null || v.isEmpty()) return d;
        long c = Long.parseLong(v.replace("#", ""), 16);
        if (v.length() == 7) c |= 0xFF000000L;
        return (int) c;
    }

    static int applyAlpha(int c, float a) {
        int al = Math.round(((c >>> 24) & 255) * a);
        return (al << 24) | (c & 0xFFFFFF);
    }

    public static void main(String[] args) throws Exception {
        String xmlPath = args[0], outPath = args[1];
        int size = args.length > 2 ? Integer.parseInt(args[2]) : 108 * 8;
        String flags = args.length > 3 ? args[3] : "";
        boolean bg = flags.contains("bg");
        boolean overlay = flags.contains("safe");

        DocumentBuilderFactory dbf = DocumentBuilderFactory.newInstance();
        dbf.setNamespaceAware(false);
        Document doc = dbf.newDocumentBuilder().parse(new File(xmlPath));
        Element root = doc.getDocumentElement();
        float vw = num(root, "viewportWidth", 108);
        float scale = size / vw;

        BufferedImage img = new BufferedImage(size, size, BufferedImage.TYPE_INT_ARGB);
        Graphics2D g = img.createGraphics();
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
        g.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY);

        if (bg) {
            g.setPaint(new LinearGradientPaint(0, 0, size, size, new float[]{0f, 0.48f, 1f},
                    new Color[]{new Color(0x1EA8F5), new Color(0x29B6F6), new Color(0x4DD0E1)}));
            g.fillRect(0, 0, size, size);
        }
        g.scale(scale, scale);

        NodeList kids = root.getChildNodes();
        int pathCount = 0;
        for (int i = 0; i < kids.getLength(); i++) {
            Node n = kids.item(i);
            if (n.getNodeType() == Node.ELEMENT_NODE && n.getNodeName().equals("path")) {
                renderPath(g, (Element) n);
                pathCount++;
            }
        }

        g.setTransform(new AffineTransform());
        if (bg || overlay) {
            g.setColor(new Color(255, 0, 0, 210));
            g.setStroke(new java.awt.BasicStroke(1.5f));
            double c = 54 * scale;
            if (bg) {
                double r = 72 * scale;
                g.draw(new Ellipse2D.Double(c - r / 2, c - r / 2, r, r));
            }
            if (overlay) {
                double r = 66 * scale;
                g.draw(new Rectangle2D.Double(c - r / 2, c - r / 2, r, r));
            }
        }
        g.dispose();
        ImageIO.write(img, "png", new File(outPath));
        System.out.println("wrote " + outPath + " " + size + "x" + size + " paths=" + pathCount);
    }

    static void renderPath(Graphics2D g, Element e) throws Exception {
        String pd = attr(e, "pathData");
        if (pd == null || pd.isEmpty()) throw new IllegalStateException("path without pathData");
        Class<?> parser = Class.forName("com.android.ide.common.vectordrawable.PathParser");
        Class<?> modeC = Class.forName("com.android.ide.common.vectordrawable.PathParser$ParseMode");
        Object mode = Enum.valueOf((Class<Enum>) modeC, "ANDROID");
        Object[] nodes = (Object[]) parser.getMethod("parsePath", String.class, modeC).invoke(null, pd, mode);

        boolean evenOdd = "evenOdd".equals(attr(e, "fillType"));
        Path2D.Float javaPath = new Path2D.Float(evenOdd ? Path2D.WIND_EVEN_ODD : Path2D.WIND_NON_ZERO);
        float minx = Float.MAX_VALUE, miny = Float.MAX_VALUE, maxx = -Float.MAX_VALUE, maxy = -Float.MAX_VALUE;
        float cx = 0, cy = 0, sx = 0, sy = 0;
        Class<?> nodeC = Class.forName("com.android.ide.common.vectordrawable.VdPath$Node");
        java.lang.reflect.Field fType = nodeC.getDeclaredField("mType");
        java.lang.reflect.Field fPts = nodeC.getDeclaredField("mParams");
        fType.setAccessible(true);
        fPts.setAccessible(true);
        for (Object n : nodes) {
            char t = ((Character) fType.get(n)).charValue();
            float[] p = (float[]) fPts.get(n);
            switch (t) {
                case 'M': cx = p[0]; cy = p[1]; sx = cx; sy = cy; javaPath.moveTo(cx, cy); break;
                case 'L': cx = p[0]; cy = p[1]; javaPath.lineTo(cx, cy); break;
                case 'C': javaPath.curveTo(p[0], p[1], p[2], p[3], p[4], p[5]); cx = p[4]; cy = p[5]; break;
                case 'Q': javaPath.quadTo(p[0], p[1], p[2], p[3]); cx = p[2]; cy = p[3]; break;
                case 'Z': javaPath.closePath(); cx = sx; cy = sy; break;
                default: throw new IllegalStateException("unsupported path command '" + t + "' in pathData");
            }
            minx = Math.min(minx, cx); maxx = Math.max(maxx, cx);
            miny = Math.min(miny, cy); maxy = Math.max(maxy, cy);
        }
        System.out.printf("  nodes=%d bounds=[%.3f,%.3f .. %.3f,%.3f]%n", nodes.length, minx, miny, maxx, maxy);

        String fill = attr(e, "fillColor");
        if (fill != null && !fill.isEmpty()) {
            int c = applyAlpha(color(e, "fillColor", 0xFF000000), num(e, "fillAlpha", 1f));
            g.setPaint(new Color((c >> 16) & 255, (c >> 8) & 255, c & 255, (c >>> 24) & 255));
            g.fill(javaPath);
        } else {
            Element grad = findGradient(e);
            if (grad != null) {
                float gsx = num(grad, "startX", 0), gsy = num(grad, "startY", 0);
                float gex = num(grad, "endX", 0), gey = num(grad, "endY", 0);
                List<float[]> offs = new ArrayList<>();
                List<Integer> cols = new ArrayList<>();
                NodeList items = grad.getChildNodes();
                for (int i = 0; i < items.getLength(); i++) {
                    Node it = items.item(i);
                    if (it.getNodeType() == Node.ELEMENT_NODE && it.getNodeName().equals("item")) {
                        Element ie = (Element) it;
                        offs.add(new float[]{num(ie, "offset", 0)});
                        cols.add(color(ie, "color", 0xFF000000));
                    }
                }
                float[] fr = new float[offs.size()];
                Color[] cc = new Color[cols.size()];
                for (int i = 0; i < offs.size(); i++) {
                    fr[i] = offs.get(i)[0];
                    int col = cols.get(i);
                    cc[i] = new Color((col >> 16) & 255, (col >> 8) & 255, col & 255);
                }
                g.setPaint(new LinearGradientPaint(gsx, gsy, gex, gey, fr, cc));
                g.fill(javaPath);
                System.out.printf("  linear gradient (%.3f,%.3f)->(%.3f,%.3f) stops=%d cols=%s%n", gsx, gsy, gex, gey, offs.size(), cols);
            } else {
                throw new IllegalStateException("path without fill or gradient");
            }
        }
        String stroke = attr(e, "strokeColor");
        if (stroke != null && !stroke.isEmpty()) {
            int c = applyAlpha(color(e, "strokeColor", 0xFF000000), num(e, "strokeAlpha", 1f));
            g.setColor(new Color((c >> 16) & 255, (c >> 8) & 255, c & 255, (c >>> 24) & 255));
            float w = num(e, "strokeWidth", 0);
            String cap = attr(e, "strokeLineCap");
            int jcap = "round".equals(cap) ? java.awt.BasicStroke.CAP_ROUND : "square".equals(cap) ? java.awt.BasicStroke.CAP_SQUARE : java.awt.BasicStroke.CAP_BUTT;
            g.setStroke(new java.awt.BasicStroke(w, jcap, java.awt.BasicStroke.JOIN_MITER));
            g.draw(javaPath);
        }
    }

    static Element findGradient(Element path) {
        NodeList kids = path.getChildNodes();
        for (int i = 0; i < kids.getLength(); i++) {
            Node n = kids.item(i);
            if (n.getNodeType() != Node.ELEMENT_NODE) continue;
            String en = n.getNodeName();
            if (en.equals("aapt:attr") || en.equals("attr")) {
                NodeList k2 = n.getChildNodes();
                for (int j = 0; j < k2.getLength(); j++) {
                    Node m = k2.item(j);
                    if (m.getNodeType() == Node.ELEMENT_NODE && m.getNodeName().equals("gradient")) return (Element) m;
                }
            }
        }
        return null;
    }
}
