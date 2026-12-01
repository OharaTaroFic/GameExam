using System.IO;
using UnityEditor;
using UnityEngine;

//コーディング体験（体験①〜③）のスクリプトを、先生が答えや空欄に戻すためのメニュー
//答えと空欄のファイルは、プロジェクトの CodingFiles/answer・CodingFiles/blank にある（Assets の外なので、生徒の画面には出ない）
//体験①〜③はそれぞれ別のファイルにあるので、ファイルを丸ごと差し替える（違う行に打ってしまった場合も直る）
//打ち間違いでコンパイルが通らない間も、Unity は前に通ったときのエディタのスクリプトで動くので、このメニューは使える
public static class CodingRestore
{
    const string Menu = "授業/コーディング/";
    const string ScriptFolder = "Assets/Script/";

    [MenuItem(Menu + "体験①（Player.cs）を答えに直す（先生用）")]
    static void AnswerPlayer() { Restore("answer", "Player.cs"); }

    [MenuItem(Menu + "体験②（GameDirector.cs）を答えに直す（先生用）")]
    static void AnswerGameDirector() { Restore("answer", "GameDirector.cs"); }

    [MenuItem(Menu + "体験③（Enemy.cs）を答えに直す（先生用）")]
    static void AnswerEnemy() { Restore("answer", "Enemy.cs"); }

    [MenuItem(Menu + "3 つとも空欄に戻す（次の授業の前に）")]
    static void BlankAll()
    {
        if (!EditorUtility.DisplayDialog("空欄に戻す", "体験①〜③の 3 つのスクリプトを、何も打っていない状態に戻します。\n生徒が打った内容は消えます。", "戻す", "やめる")) { return; }
        RestoreAll("blank");
    }

    //確認の画面を出さずに 3 つとも戻す（kind は "answer" か "blank"）
    public static void RestoreAll(string kind)
    {
        foreach (var name in new[] { "Player.cs", "GameDirector.cs", "Enemy.cs" }) { Restore(kind, name, false); }
        AssetDatabase.Refresh();
    }

    public static void Restore(string kind, string name, bool refresh = true)
    {
        string src = Path.Combine(Path.GetDirectoryName(Application.dataPath), "CodingFiles", kind, name);
        if (!File.Exists(src)) { Debug.LogError("元のファイルが見つかりません: " + src); return; }
        File.Copy(src, ScriptFolder + name, true);
        Debug.Log((kind == "answer" ? "答えに直しました: " : "空欄に戻しました: ") + name);
        if (refresh) { AssetDatabase.ImportAsset(ScriptFolder + name); }
    }
}
