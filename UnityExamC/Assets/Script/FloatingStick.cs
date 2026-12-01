using UnityEngine;
using UnityEngine.EventSystems;
using UnityEngine.InputSystem.Layouts;
using UnityEngine.InputSystem.OnScreen;

//画面のスティック（触った場所に出る、ぷにっと伸びるスティック。白猫プロジェクトの「ぷにコン」に寄せた）
//このオブジェクトの範囲（今は画面全体）のどこを触っても、そこにスティックが出る
//指を動かした向きと倒し具合（0〜1）が、ゲームパッドの左スティックとして入る（Player はそれを読んで動く。PC ではマウスでつかんで動かせる）
//指が輪の外まで出たら、根元ごと指の方へ引っ張る（起点が指についてくる。切り返しが楽になる）
//見た目と出る・消える動きは PuniStickGraphic が描く（Land のランドコンと同じ形）
public class FloatingStick : OnScreenControl, IPointerDownHandler, IInitializePotentialDragHandler, IDragHandler, IPointerUpHandler
{
    [InputControl(layout = "Vector2")]
    [SerializeField] string m_ControlPath = "<Gamepad>/leftStick";
    protected override string controlPathInternal { get => m_ControlPath; set => m_ControlPath = value; }

    [Label("ぷにっと伸びる絵")] public PuniStickGraphic Graphic;

    RectTransform _area;
    Vector2 _origin;     //根元（この範囲の中の位置。指が輪の外へ出るとついてくる）
    int _pointerId = -1; //動かしている指（2 本目の指は無視する）

    void Awake()
    {
        _area = (RectTransform)transform;
        if (Graphic != null) { Graphic.HideNow(); }
    }

    public void OnPointerDown(PointerEventData e)
    {
        if (_pointerId != -1) { return; }
        _pointerId = e.pointerId;
        _origin = ToLocal(e);
        if (Graphic != null) { Graphic.Show(ToGraphic(_origin)); }
        SendValueToControl(Vector2.zero);
    }

    //少し動かしただけでもすぐ反応するように、ドラッグの「遊び」をなくす
    public void OnInitializePotentialDrag(PointerEventData e)
    {
        e.useDragThreshold = false;
    }

    public void OnDrag(PointerEventData e)
    {
        if (e.pointerId != _pointerId) { return; }
        var p = ToLocal(e);
        float r = MoveRadius();
        var d = p - _origin;
        float dist = d.magnitude;
        if (dist > r)
        {
            //輪の外へ出た分だけ、根元を指の方へ動かす
            _origin += d * ((dist - r) / dist);
            d = p - _origin;
        }
        if (Graphic != null) { Graphic.SetPoints(ToGraphic(_origin), ToGraphic(_origin + d)); }
        SendValueToControl(r > 0 ? Vector2.ClampMagnitude(d / r, 1f) : Vector2.zero);
    }

    public void OnPointerUp(PointerEventData e)
    {
        if (e.pointerId != _pointerId) { return; }
        _pointerId = -1;
        if (Graphic != null) { Graphic.Release(); }
        SendValueToControl(Vector2.zero);
    }

    protected override void OnDisable()
    {
        _pointerId = -1;
        if (Graphic != null) { Graphic.HideNow(); }
        if (Application.isPlaying) { SendValueToControl(Vector2.zero); }
        base.OnDisable();
    }

    //指の玉が動ける半径（この範囲の中の長さ）
    float MoveRadius()
    {
        if (Graphic == null) { return 110f; }
        //絵とこの範囲の大きさの比（同じ大きさに置いてあれば 1）
        float ratio = Graphic.rectTransform.lossyScale.x / Mathf.Max(_area.lossyScale.x, 1e-6f);
        return Graphic.MoveRadius * ratio;
    }

    //画面上の位置を、この範囲の中の位置に直す
    Vector2 ToLocal(PointerEventData e)
    {
        RectTransformUtility.ScreenPointToLocalPointInRectangle(_area, e.position, e.pressEventCamera, out var local);
        return local;
    }

    //この範囲の中の位置を、絵の中の位置に直す
    Vector2 ToGraphic(Vector2 areaLocal)
    {
        var world = _area.TransformPoint(areaLocal);
        return Graphic.rectTransform.InverseTransformPoint(world);
    }
}
