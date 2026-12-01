using System.Collections.Generic;
using UnityEngine;
using UnityEngine.UI;

//ぷにっと伸びるスティックの絵（FloatingStick が動かす）
//触った点の玉（根元）と指の玉を、くびれた首でつないだ形を、その場で描く。伸ばすほど根元が縮み、首が細くなる
//出るときは小さい玉から膨らみ、離すと根元へ縮んで戻りながら薄くなって消える
//形の計算は Land（ブラウザのゲーム）のランドコン（src/input.ts の blobPath）と同じ。
//大きさは Land の値（幅 390 の画面のときのドット）を、この絵の幅に合わせて伸び縮みさせたもの
//この絵は、スティックの範囲（StickArea）と同じ大きさに広げて置く
public class PuniStickGraphic : MaskableGraphic
{
    [Header("大きさ（Land の値。幅 390 の画面のときのドット）")]
    [Label("大きさの倍率")] public float SizeScale = 1.25f;
    [Label("指の玉が動ける半径")] public float Radius = 56f;
    [Label("根元の玉の半径")] public float BaseRadius = 26f;
    [Label("指の玉の半径")] public float TipRadius = 22f;
    [Label("白い玉の半径")] public float DotRadius = 12f;

    [Header("色")]
    [Label("体の色（上）")] public Color TopColor = new Color32(0x7f, 0xb6, 0xff, 0xff);
    [Label("体の色（下）")] public Color BottomColor = new Color32(0x2f, 0x6f, 0xe0, 0xff);
    [Label("体の濃さ"), Range(0, 1)] public float FillAlpha = 0.85f;
    [Label("ふちの色")] public Color EdgeColor = new Color32(0x0d, 0x3a, 0x8a, 0xff);
    [Label("ふちの太さ")] public float EdgeWidth = 3f;
    [Label("白い玉の色")] public Color DotColor = Color.white;
    [Label("白い玉のふちの太さ")] public float DotEdgeWidth = 1.5f;
    [Label("影の色")] public Color ShadowColor = new Color(0, 0, 0, 0.35f);

    [Header("動き")]
    [Label("出るときの長さ（秒）")] public float AppearTime = 0.12f;
    [Label("消えるときの長さ（秒）")] public float ReleaseTime = 0.15f;

    const float ShadowOffset = 2f; //影を下へずらす量（Land のドット）
    const float ShadowBlur = 3f;   //影のぼかし幅（Land のドット）

    Vector2 _origin; //根元（この絵の中の位置）
    Vector2 _tip;    //指の玉の位置
    bool _shown;
    float _alpha = 1f;
    float _scale = 1f;
    float _appearT = 1f;   //出る動きの進み具合（1 で終わり）
    float _releaseT = 1f;  //消える動きの進み具合（1 で終わり）
    Vector2 _releaseFrom;

    readonly List<Vector2> _outline = new List<Vector2>();
    readonly List<int> _tris = new List<int>();

    /// <summary>Land の 1 ドットが、この絵の中でどれだけの長さか</summary>
    float Px => rectTransform.rect.width / 390f;

    /// <summary>指の玉が動ける半径（この絵の中の長さ）</summary>
    public float MoveRadius => Radius * Px * SizeScale;

    protected override void Awake()
    {
        base.Awake();
        raycastTarget = false; //触るのはスティックの範囲（StickArea）が受ける
    }

    /// <summary>触った点に出す</summary>
    public void Show(Vector2 origin)
    {
        _origin = origin;
        _tip = origin;
        _shown = true;
        _alpha = 1f;
        _appearT = 0f;
        _releaseT = 1f;
        UpdateScale();
        SetVerticesDirty();
    }

    /// <summary>根元と指の玉の位置を決める</summary>
    public void SetPoints(Vector2 origin, Vector2 tip)
    {
        _origin = origin;
        _tip = tip;
        SetVerticesDirty();
    }

    /// <summary>離したとき：根元へ縮んで戻りながら消える</summary>
    public void Release()
    {
        if (!_shown) { return; }
        _releaseFrom = _tip;
        _releaseT = 0f;
    }

    /// <summary>動きなしですぐ消す</summary>
    public void HideNow()
    {
        _shown = false;
        _releaseT = 1f;
        SetVerticesDirty();
    }

    void Update()
    {
        if (!_shown) { return; }
        float dt = Time.unscaledDeltaTime;
        if (_appearT < 1f)
        {
            _appearT = AppearTime > 0 ? Mathf.Min(_appearT + dt / AppearTime, 1f) : 1f;
            UpdateScale();
            SetVerticesDirty();
        }
        if (_releaseT < 1f)
        {
            _releaseT = ReleaseTime > 0 ? Mathf.Min(_releaseT + dt / ReleaseTime, 1f) : 1f;
            float e = 1f - Mathf.Pow(1f - _releaseT, 3f); //最初に速く、最後にゆっくり
            _tip = Vector2.Lerp(_releaseFrom, _origin, e);
            _alpha = 1f - _releaseT;
            if (_releaseT >= 1f) { _shown = false; }
            SetVerticesDirty();
        }
    }

    //出るときの膨らみ：0.5 倍 → 1.08 倍（7 割の所）→ 1 倍。全体に ease-out をかける（Land と同じ）
    void UpdateScale()
    {
        float t = _appearT;
        float p = 1f - (1f - t) * (1f - t);
        _scale = p < 0.7f ? Mathf.Lerp(0.5f, 1.08f, p / 0.7f) : Mathf.Lerp(1.08f, 1f, (p - 0.7f) / 0.3f);
    }

    protected override void OnPopulateMesh(VertexHelper vh)
    {
        vh.Clear();
        if (!_shown || _alpha <= 0f) { return; }

        float px = Px;
        float k = px * SizeScale * _scale;
        float feather = Feather();
        Vector2 o = _origin;
        Vector2 t = o + (_tip - o) * _scale;

        BuildOutline(o, t, k);
        if (_outline.Count < 3) { return; }
        Triangulate(_outline, _tris);

        //体の上下の範囲（色の上下の基準）
        float minY = float.MaxValue, maxY = float.MinValue;
        foreach (var p in _outline) { minY = Mathf.Min(minY, p.y); maxY = Mathf.Max(maxY, p.y); }

        float edge = EdgeWidth * px;

        //影（体とふちの形を下へずらし、外側をぼかす）
        var shadowOff = new Vector2(0, -ShadowOffset * px);
        var shadowColor = Mul(ShadowColor, _alpha);
        AddFill(vh, _outline, _tris, shadowOff, edge * 0.5f, _ => shadowColor);
        AddRing(vh, _outline, shadowOff, edge * 0.5f, edge * 0.5f + ShadowBlur * px, shadowColor, Mul(shadowColor, 0f));

        //体（上から下へのグラデーション）
        AddFill(vh, _outline, _tris, Vector2.zero, 0f, p =>
        {
            float u = maxY > minY ? (p.y - minY) / (maxY - minY) : 0.5f;
            var c = Color.Lerp(BottomColor, TopColor, u);
            c.a = FillAlpha * _alpha;
            return c;
        });

        //ふち（外側と内側の端を 1 画素ほどぼかしてギザギザを抑える）
        var ec = Mul(EdgeColor, _alpha);
        var ec0 = Mul(EdgeColor, 0f);
        AddRing(vh, _outline, Vector2.zero, -edge * 0.5f - feather, -edge * 0.5f, ec0, ec);
        AddRing(vh, _outline, Vector2.zero, -edge * 0.5f, edge * 0.5f, ec, ec);
        AddRing(vh, _outline, Vector2.zero, edge * 0.5f, edge * 0.5f + feather, ec, ec0);

        //指の先の白い玉と、つや
        float dotR = DotRadius * k;
        AddDot(vh, t, dotR, DotEdgeWidth * px, feather);
    }

    //画面の 1 画素の長さ（この絵の中の長さ）
    float Feather()
    {
        var c = canvas;
        float sf = c != null ? c.scaleFactor : 1f;
        return sf > 0 ? 1.2f / sf : 1.2f;
    }

    static Color Mul(Color c, float a) { c.a *= a; return c; }

    // ---- 形を作る ----

    //輪郭の点を、左回り（反時計回り）に並べる
    void BuildOutline(Vector2 o, Vector2 t, float k)
    {
        _outline.Clear();
        float R = Radius * Px * SizeScale * _scale;
        float d = Vector2.Distance(o, t);
        float tt = R > 0 ? Mathf.Min(d / R, 1f) : 0f; //伸び具合 0〜1
        float r0 = BaseRadius * k * (1f - 0.4f * tt);
        float r1 = TipRadius * k;

        if (d <= Mathf.Abs(r0 - r1) + 1f * Px)
        {
            AddArc(t, Mathf.Max(r0, r1), 0f, Mathf.PI * 2f, true, false);
            return;
        }

        float th = Mathf.Atan2(t.y - o.y, t.x - o.x);
        float al = Mathf.Acos(Mathf.Clamp((r0 - r1) / d, -1f, 1f)); //2 つの玉に共通に接する線の角度
        Vector2 A0 = o + r0 * Dir(th + al), A1 = t + r1 * Dir(th + al);
        Vector2 B1 = t + r1 * Dir(th - al), B0 = o + r0 * Dir(th - al);

        //首のくびれ：伸ばすほど（伸び具合の 2 乗の割合で）、2 つの玉の中間から横へ w 離れた点を通る曲線に寄せる
        float w = Mathf.Min(r0, r1) * (1f - 0.45f * tt);
        Vector2 m = (o + t) * 0.5f;
        Vector2 n = Dir(th + Mathf.PI / 2f);
        float pinch = tt * tt;
        Vector2 Ma = Vector2.Lerp((A0 + A1) * 0.5f, m + n * w, pinch);
        Vector2 Mb = Vector2.Lerp((B0 + B1) * 0.5f, m - n * w, pinch);

        //左回り（反時計回り）に並べる。つなぎ目の点は 1 回だけ入れる:
        //  B0 → 首 Mb → B1 → 指の玉の外側（th-al から th+al へ）→ A1 → 首 Ma → A0 → 根元の玉の外側（th+al から th-al+2π へ）→ B0 に戻る
        AddQuad(B0, Mb, B1, true);
        AddArc(t, r1, th - al, th + al, false, true);
        AddQuad(A1, Ma, A0, false);
        AddArc(o, r0, th + al, th - al + Mathf.PI * 2f, false, false);
    }

    static Vector2 Dir(float a) => new Vector2(Mathf.Cos(a), Mathf.Sin(a));

    //円弧の点を足す。includeStart / includeEnd で、両端の点を入れるかを決める
    void AddArc(Vector2 c, float r, float a0, float a1, bool includeStart, bool includeEnd)
    {
        int seg = Mathf.Max(4, Mathf.CeilToInt(Mathf.Abs(a1 - a0) / (Mathf.PI * 2f) * 48f));
        int from = includeStart ? 0 : 1;
        int to = includeEnd ? seg : seg - 1;
        for (int i = from; i <= to; i++)
        {
            float a = Mathf.Lerp(a0, a1, (float)i / seg);
            _outline.Add(c + r * Dir(a));
        }
    }

    void AddQuad(Vector2 p0, Vector2 c, Vector2 p1, bool includeStart)
    {
        const int seg = 10;
        for (int i = includeStart ? 0 : 1; i <= seg; i++)
        {
            float s = (float)i / seg;
            float u = 1f - s;
            _outline.Add(u * u * p0 + 2f * u * s * c + s * s * p1);
        }
    }

    // ---- 描く ----

    //輪郭の中を塗る。grow だけ外へ広げる（影用）
    void AddFill(VertexHelper vh, List<Vector2> pts, List<int> tris, Vector2 offset, float grow, System.Func<Vector2, Color> colorOf)
    {
        int start = vh.currentVertCount;
        for (int i = 0; i < pts.Count; i++)
        {
            var p = pts[i] + Normal(pts, i) * grow + offset;
            vh.AddVert(p, colorOf(pts[i]), Vector2.zero);
        }
        for (int i = 0; i < tris.Count; i += 3)
        {
            vh.AddTriangle(start + tris[i], start + tris[i + 1], start + tris[i + 2]);
        }
    }

    //輪郭に沿った帯（内側 inner から外側 outer まで。色は内側 c0 から外側 c1 へ）
    void AddRing(VertexHelper vh, List<Vector2> pts, Vector2 offset, float inner, float outer, Color c0, Color c1)
    {
        int start = vh.currentVertCount;
        int n = pts.Count;
        for (int i = 0; i < n; i++)
        {
            var nr = Normal(pts, i);
            vh.AddVert(pts[i] + nr * inner + offset, c0, Vector2.zero);
            vh.AddVert(pts[i] + nr * outer + offset, c1, Vector2.zero);
        }
        for (int i = 0; i < n; i++)
        {
            int a = start + i * 2, b = start + ((i + 1) % n) * 2;
            vh.AddTriangle(a, b, a + 1);
            vh.AddTriangle(a + 1, b, b + 1);
        }
    }

    //点 i での外向きの向き（左回りの輪郭。両側の辺の向きを平均し、角で細くならないよう長さを補う）
    static Vector2 Normal(List<Vector2> pts, int i)
    {
        int n = pts.Count;
        var prev = pts[(i - 1 + n) % n];
        var cur = pts[i];
        var next = pts[(i + 1) % n];
        var e0 = (cur - prev).normalized;
        var e1 = (next - cur).normalized;
        var n0 = new Vector2(e0.y, -e0.x);
        var n1 = new Vector2(e1.y, -e1.x);
        var nm = (n0 + n1);
        if (nm.sqrMagnitude < 1e-8f) { return n1; }
        nm.Normalize();
        float dot = Vector2.Dot(nm, n1);
        return nm / Mathf.Max(dot, 0.5f);
    }

    //白い玉（ふち付き）と、左上のつや
    void AddDot(VertexHelper vh, Vector2 c, float r, float edge, float feather)
    {
        const int seg = 32;
        var dc = Mul(DotColor, _alpha);
        var ec = Mul(EdgeColor, _alpha);
        var ec0 = Mul(EdgeColor, 0f);

        //中を塗る（扇形）
        int start = vh.currentVertCount;
        vh.AddVert(c, dc, Vector2.zero);
        for (int i = 0; i < seg; i++) { vh.AddVert(c + r * Dir(Mathf.PI * 2f * i / seg), dc, Vector2.zero); }
        for (int i = 0; i < seg; i++) { vh.AddTriangle(start, start + 1 + i, start + 1 + (i + 1) % seg); }

        //ふち
        AddCircleRing(vh, c, r - edge * 0.5f - feather, r - edge * 0.5f, ec0, ec, seg);
        AddCircleRing(vh, c, r - edge * 0.5f, r + edge * 0.5f, ec, ec, seg);
        AddCircleRing(vh, c, r + edge * 0.5f, r + edge * 0.5f + feather, ec, ec0, seg);

        //つや：玉の左上（中心から左へ 0.3、上へ 0.4 の所）から、白 0.85 → 0.77r 先で 0（玉の外には出さない）
        var gc = new Vector2(c.x - 0.3f * r, c.y + 0.4f * r);
        float reach = 0.77f * r;
        var white = new Color(1, 1, 1, 0.85f * _alpha);
        start = vh.currentVertCount;
        vh.AddVert(gc, white, Vector2.zero);
        for (int i = 0; i < seg; i++)
        {
            var u = Dir(Mathf.PI * 2f * i / seg);
            //玉の円と交わる所までで止める
            var f = gc - c;
            float b = Vector2.Dot(f, u);
            float cc = f.sqrMagnitude - r * r;
            float toEdge = -b + Mathf.Sqrt(Mathf.Max(b * b - cc, 0f));
            float len = Mathf.Min(reach, toEdge);
            var col = white;
            col.a *= Mathf.Clamp01(1f - len / reach);
            vh.AddVert(gc + u * len, col, Vector2.zero);
        }
        for (int i = 0; i < seg; i++) { vh.AddTriangle(start, start + 1 + i, start + 1 + (i + 1) % seg); }
    }

    static void AddCircleRing(VertexHelper vh, Vector2 c, float r0, float r1, Color c0, Color c1, int seg)
    {
        int start = vh.currentVertCount;
        for (int i = 0; i < seg; i++)
        {
            var u = Dir(Mathf.PI * 2f * i / seg);
            vh.AddVert(c + u * r0, c0, Vector2.zero);
            vh.AddVert(c + u * r1, c1, Vector2.zero);
        }
        for (int i = 0; i < seg; i++)
        {
            int a = start + i * 2, b = start + ((i + 1) % seg) * 2;
            vh.AddTriangle(a, b, a + 1);
            vh.AddTriangle(a + 1, b, b + 1);
        }
    }

    //輪郭（左回り）を三角形に分ける（耳を 1 つずつ切り取るやり方）
    static void Triangulate(List<Vector2> pts, List<int> tris)
    {
        tris.Clear();
        var idx = new List<int>(pts.Count);
        for (int i = 0; i < pts.Count; i++) { idx.Add(i); }
        int guard = pts.Count * pts.Count;
        while (idx.Count > 3 && guard-- > 0)
        {
            bool cut = false;
            for (int j = 0; j < idx.Count; j++)
            {
                int ia = idx[(j - 1 + idx.Count) % idx.Count], ib = idx[j], ic = idx[(j + 1) % idx.Count];
                Vector2 a = pts[ia], b = pts[ib], c = pts[ic];
                if (Cross(a, b, c) <= 1e-6f) { continue; } //へこんだ角は耳ではない
                bool inside = false;
                for (int q = 0; q < idx.Count; q++)
                {
                    int iq = idx[q];
                    if (iq == ia || iq == ib || iq == ic) { continue; }
                    if (InTriangle(pts[iq], a, b, c)) { inside = true; break; }
                }
                if (inside) { continue; }
                tris.Add(ia); tris.Add(ib); tris.Add(ic);
                idx.RemoveAt(j);
                cut = true;
                break;
            }
            if (!cut)
            {
                //まっすぐ並んだ点などで耳が見つからないときは、いちばん平らな角の点を外して続ける
                int best = 0; float bestAbs = float.MaxValue;
                for (int j = 0; j < idx.Count; j++)
                {
                    float cr = Mathf.Abs(Cross(pts[idx[(j - 1 + idx.Count) % idx.Count]], pts[idx[j]], pts[idx[(j + 1) % idx.Count]]));
                    if (cr < bestAbs) { bestAbs = cr; best = j; }
                }
                idx.RemoveAt(best);
            }
        }
        if (idx.Count == 3) { tris.Add(idx[0]); tris.Add(idx[1]); tris.Add(idx[2]); }
    }

    static float Cross(Vector2 a, Vector2 b, Vector2 c) => (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

    static bool InTriangle(Vector2 p, Vector2 a, Vector2 b, Vector2 c)
    {
        return Cross(a, b, p) >= 0 && Cross(b, c, p) >= 0 && Cross(c, a, p) >= 0;
    }
}
