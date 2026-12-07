<%@ WebHandler Language="C#" Class="AdminApi" %>
// Admin + register API for the game DB. C# 4 syntax only (compiled by IIS/.NET 4 at runtime).
using System;
using System.Collections.Generic;
using System.Configuration;
using System.Data;
using System.Data.SqlClient;
using System.Security.Cryptography;
using System.ServiceModel;
using System.Text;
using System.Text.RegularExpressions;
using System.Web;
using System.Web.Script.Serialization;
using System.Web.SessionState;

[ServiceContract(Name = "ICenterService", Namespace = "http://tempuri.org/")]
public interface ICenterLite
{
    [OperationContract] bool SystemNotice(string msg);
    [OperationContract] bool KitoffUser(int playerID, string msg);
    [OperationContract] bool ReLoadServerList();
    [OperationContract] bool MailNotice(int playerID);
    [OperationContract] bool Reload(string type);
}

public class AdminApi : IHttpHandler, IRequiresSessionState
{
    public bool IsReusable { get { return false; } }

    static string Cs { get { var b = new SqlConnectionStringBuilder(ConfigurationManager.AppSettings["conString"]); b.Enlist = false; return b.ConnectionString; } }

    HttpContext ctx;
    string P(string name) { string v = ctx.Request.Form[name] ?? ctx.Request.QueryString[name]; return v == null ? "" : v.Trim(); }
    int PI(string name, int def) { int v; return int.TryParse(P(name), out v) ? v : def; }

    public void ProcessRequest(HttpContext context)
    {
        ctx = context;
        context.Response.ContentType = "application/json; charset=utf-8";
        context.Response.Cache.SetCacheability(HttpCacheability.NoCache);
        object result;
        try
        {
            string action = P("action");
            if (action == "register") result = Register();
            else if (action == "login") result = Login();
            else if (action == "logout") { context.Session.Clear(); result = Ok(null); }
            else if (!IsAdmin()) result = Err("Chưa đăng nhập admin");
            else if (context.Request.HttpMethod != "POST") result = Err("Chỉ nhận POST");
            else result = Dispatch(action);
        }
        catch (Exception ex)
        {
            result = Err(ex.Message);
        }
        var js = new JavaScriptSerializer();
        js.MaxJsonLength = int.MaxValue;
        context.Response.Write(js.Serialize(result));
    }

    object Dispatch(string a)
    {
        switch (a)
        {
            case "me": return Ok(ctx.Session["admin"]);
            case "stats": return Stats();
            case "players": return Players();
            case "player": return Player();
            case "player_save": return PlayerSave();
            case "ban": return Ban(true);
            case "unban": return Ban(false);
            case "kick": return Kick();
            case "item_delete": return Ok(Exec("DELETE FROM dbo.Sys_Users_Goods WHERE ItemID=@id", "@id", PI("id", 0)));
            case "send_item": return SendItem();
            case "send_money": return SendMoney();
            case "create_account": return CreateAccount();
            case "templates": return Templates();
            case "template_save": return TemplateSave();
            case "shop": return Shop();
            case "shop_save": return ShopSave();
            case "shop_delete": return Ok(Exec("DELETE FROM dbo.Shop WHERE ID=@id", "@id", PI("id", 0)));
            case "config": return Ok(Query("SELECT Name, Value FROM dbo.Server_Config ORDER BY Name"));
            case "config_save": return ConfigSave();
            case "servers": return Ok(Query("SELECT ID, Name, IP, Port, State, Online, Total, Room, MustLevel, LowestLevel, Remark FROM dbo.Server_List ORDER BY ID"));
            case "server_save": return ServerSave();
            case "actives": return Ok(Query("SELECT a.ActiveID, a.Title, a.Description, a.StartDate, a.EndDate, (SELECT COUNT(*) FROM dbo.Active_Number n WHERE n.ActiveID=a.ActiveID) AS Codes, (SELECT COUNT(*) FROM dbo.Active_Number n WHERE n.ActiveID=a.ActiveID AND n.PullDown=1) AS Used FROM dbo.Active a ORDER BY a.ActiveID"));
            case "codes": return Ok(Query("SELECT TOP 500 AwardID, PullDown, UserID, GetDate FROM dbo.Active_Number WHERE ActiveID=@id ORDER BY PullDown, AwardID", "@id", PI("id", 0)));
            case "codes_gen": return CodesGen();
            case "mails": return Ok(Query("SELECT TOP 100 ID, Sender, Receiver, Title, Gold, Money, Annex1Name, IsRead, SendTime FROM dbo.User_Messages ORDER BY ID DESC"));
            case "notice": return Ok(Center(delegate(ICenterLite c) { return c.SystemNotice(P("msg")); }));
            case "reload": return Ok(Center(delegate(ICenterLite c) { return c.Reload(P("type")); }));
            case "reload_servers": return Ok(Center(delegate(ICenterLite c) { return c.ReLoadServerList(); }));
            case "sql": return RawSql();
        }
        return Err("Action không hợp lệ: " + a);
    }

    // ---------- auth ----------
    bool IsAdmin() { return ctx.Session["admin"] != null; }

    object Login()
    {
        string u = ConfigurationManager.AppSettings["AdminUser"], p = ConfigurationManager.AppSettings["AdminPass"];
        if (ctx.Request.HttpMethod == "POST" && P("user") == u && P("pass") == p) { ctx.Session["admin"] = u; return Ok(u); }
        System.Threading.Thread.Sleep(800); // slow down brute force
        return Err("Sai tài khoản hoặc mật khẩu admin");
    }

    // ---------- public register ----------
    static readonly Regex UserRe = new Regex("^[a-zA-Z0-9_]{4,20}$");

    object Register()
    {
        if (ctx.Request.HttpMethod != "POST") return Err("Chỉ nhận POST");
        return DoCreateAccount(P("user"), P("pass"), P("nick"), P("sex") != "0", Cfg("RegisterBonusMoney"), 0, 0);
    }

    object CreateAccount()
    {
        return DoCreateAccount(P("user"), P("pass"), P("nick"), P("sex") != "0", PI("money", 0), PI("gold", 0), PI("gifttoken", 0));
    }

    int Cfg(string key) { int v; return int.TryParse(ConfigurationManager.AppSettings[key], out v) ? v : 0; }

    object DoCreateAccount(string user, string pass, string nick, bool male, int money, int gold, int gift)
    {
        if (!UserRe.IsMatch(user)) return Err("Tên đăng nhập 4-20 ký tự: chữ không dấu, số, _");
        if (pass.Length < 6 || pass.Length > 32 || Regex.IsMatch(pass, "[^\\x21-\\x7E]")) return Err("Mật khẩu 6-32 ký tự, không dấu, không khoảng trắng");
        if (nick == "") nick = user;
        if (nick.Length < 2 || nick.Length > 14 || Regex.IsMatch(nick, "[,<>'\"&]")) return Err("Tên nhân vật 2-14 ký tự, không chứa , < > ' \" &");
        if (Convert.ToInt32(Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail WHERE UserName=@u", "@u", user)) > 0) return Err("Tên đăng nhập đã tồn tại");
        using (var con = new SqlConnection(Cs))
        using (var cmd = new SqlCommand("dbo.SP_Account_Register", con))
        {
            cmd.CommandType = CommandType.StoredProcedure;
            cmd.Parameters.AddWithValue("@UserName", user);
            cmd.Parameters.AddWithValue("@PassWord", Md5(pass));
            cmd.Parameters.AddWithValue("@NickName", nick);
            cmd.Parameters.AddWithValue("@Sex", male);
            cmd.Parameters.AddWithValue("@Money", money);
            cmd.Parameters.AddWithValue("@Gold", gold);
            cmd.Parameters.AddWithValue("@GiftToken", gift);
            var r = cmd.Parameters.Add("@ret", SqlDbType.Int); r.Direction = ParameterDirection.ReturnValue;
            con.Open(); cmd.ExecuteNonQuery();
            int ret = (int)r.Value;
            if (ret == 5) return Err("Tên nhân vật đã có người dùng");
            if (ret != 0) return Err("Đăng ký thất bại (" + ret + ")");
        }
        var d = new Dictionary<string, object>();
        d["user"] = user; d["playUrl"] = ConfigurationManager.AppSettings["PlayUrl"];
        return Ok(d);
    }

    // ---------- dashboard ----------
    object Stats()
    {
        var d = new Dictionary<string, object>();
        d["accounts"] = Scalar("SELECT COUNT(DISTINCT UserName) FROM dbo.Sys_Users_Detail");
        d["characters"] = Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail");
        d["online"] = Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail WHERE State <> 0");
        d["banned"] = Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail WHERE IsExist = 0");
        d["newToday"] = Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail WHERE Date >= CAST(GETDATE() AS DATE)");
        d["loginToday"] = Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail WHERE LastDate >= CAST(GETDATE() AS DATE)");
        d["templates"] = Scalar("SELECT COUNT(*) FROM dbo.Shop_Goods");
        d["shop"] = Scalar("SELECT COUNT(*) FROM dbo.Shop");
        d["servers"] = Query("SELECT ID, Name, IP, Port, State, Online, Total FROM dbo.Server_List ORDER BY ID");
        d["top"] = Query("SELECT TOP 10 UserID, NickName, Grade, GP, FightPower, Win, Total FROM dbo.Sys_Users_Detail ORDER BY GP DESC");
        return Ok(d);
    }

    // ---------- players ----------
    const string PlayerCols = "u.UserID, u.UserName, u.NickName, u.Sex, u.Grade, u.GP, u.Gold, u.Money, u.GiftToken, u.State, u.IsExist, u.ForbidDate, u.ForbidReason, u.LastDate, u.Date AS ActiveDate, u.ActiveIP, u.FightPower, u.Win, u.Total, 0 AS VIPLevel, u.ConsortiaID";

    object Players()
    {
        string q = P("q");
        int id; int.TryParse(q, out id);
        return Ok(Query("SELECT TOP 100 " + PlayerCols + " FROM dbo.Sys_Users_Detail u WHERE @q = N'' OR u.UserID = @id OR u.UserName LIKE @like OR u.NickName LIKE @like ORDER BY u.UserID DESC",
            "@q", q, "@id", id, "@like", "%" + q + "%"));
    }

    object Player()
    {
        int id = PI("id", 0);
        var d = new Dictionary<string, object>();
        var rows = Query("SELECT " + PlayerCols + " FROM dbo.Sys_Users_Detail u WHERE u.UserID=@id", "@id", id);
        if (rows.Count == 0) return Err("Không tìm thấy nhân vật");
        d["info"] = rows[0];
        d["items"] = Query("SELECT g.ItemID, g.TemplateID, ISNULL(s.Name, N'?') AS Name, ISNULL(s.CategoryID, 0) AS CategoryID, g.Place, g.BagType, g.Count, g.StrengthenLevel, g.ValidDate, g.IsBinds, g.IsExist, g.BeginDate FROM dbo.Sys_Users_Goods g LEFT JOIN dbo.Shop_Goods s ON s.TemplateID = g.TemplateID WHERE g.UserID=@id AND g.IsExist=1 ORDER BY g.BagType, g.Place", "@id", id);
        return Ok(d);
    }

    object PlayerSave()
    {
        int id = PI("id", 0);
        var info = Query("SELECT State FROM dbo.Sys_Users_Detail WHERE UserID=@id", "@id", id);
        if (info.Count == 0) return Err("Không tìm thấy nhân vật");
        // while online the game server keeps its own copy and overwrites the DB: kick first
        if (Convert.ToInt32(info[0]["State"]) != 0 && P("force") != "1")
            return Err("Người chơi đang online. Kick trước rồi sửa (dữ liệu sẽ bị server ghi đè).");
        string nick = P("NickName");
        if (nick != "" && Convert.ToInt32(Scalar("SELECT COUNT(*) FROM dbo.Sys_Users_Detail WHERE NickName=@n AND UserID<>@id", "@n", nick, "@id", id)) > 0)
            return Err("Tên nhân vật đã tồn tại");
        Exec("UPDATE dbo.Sys_Users_Detail SET NickName = CASE WHEN @nick = N'' THEN NickName ELSE @nick END, Gold=@gold, Money=@money, GiftToken=@gift, Grade=@grade, GP=@gp WHERE UserID=@id",
            "@nick", nick, "@gold", PI("Gold", 0), "@money", PI("Money", 0), "@gift", PI("GiftToken", 0), "@grade", Math.Max(1, PI("Grade", 1)), "@gp", PI("GP", 0), "@id", id);
        string pw = P("NewPassword");
        if (pw != "")
        {
            Exec("UPDATE dbo.Sys_Users_Detail SET Password=@p WHERE UserID=@id", "@p", Md5(pw), "@id", id);
        }
        return Ok(null);
    }

    object Ban(bool ban)
    {
        int id = PI("id", 0);
        int days = PI("days", 3650);
        Exec("UPDATE dbo.Sys_Users_Detail SET IsExist=@e, ForbidDate=@d, ForbidReason=@r WHERE UserID=@id",
            "@e", !ban, "@d", ban ? DateTime.Now.AddDays(days) : DateTime.Now, "@r", ban ? (P("reason") == "" ? "Vi phạm" : P("reason")) : "", "@id", id);
        if (ban) Center(delegate(ICenterLite c) { return c.KitoffUser(id, "Tài khoản bị khóa: " + P("reason")); });
        return Ok(null);
    }

    object Kick()
    {
        int id = PI("id", 0);
        bool r = Center(delegate(ICenterLite c) { return c.KitoffUser(id, P("msg") == "" ? "Bạn bị admin mời ra khỏi game" : P("msg")); });
        Exec("UPDATE dbo.Sys_Users_Detail SET State=0 WHERE UserID=@id", "@id", id);
        return Ok(r);
    }

    List<int> Targets()
    {
        var ids = new List<int>();
        if (P("all") == "1")
        {
            foreach (var r in Query("SELECT UserID FROM dbo.Sys_Users_Detail WHERE IsExist=1")) ids.Add(Convert.ToInt32(r["UserID"]));
            return ids;
        }
        foreach (string s in P("to").Split(new[] { ',', ';', ' ', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            int id;
            object v = int.TryParse(s, out id) ? Scalar("SELECT UserID FROM dbo.Sys_Users_Detail WHERE UserID=@id", "@id", id)
                                                : Scalar("SELECT UserID FROM dbo.Sys_Users_Detail WHERE NickName=@n OR UserName=@n", "@n", s.Trim());
            if (v != null && v != DBNull.Value) ids.Add(Convert.ToInt32(v));
        }
        return ids;
    }

    object SendItem()
    {
        int tpl = PI("templateId", 0);
        if (Convert.ToInt32(Scalar("SELECT COUNT(*) FROM dbo.Shop_Goods WHERE TemplateID=@t", "@t", tpl)) == 0) return Err("TemplateID không tồn tại");
        var ids = Targets(); if (ids.Count == 0) return Err("Không có người nhận hợp lệ");
        foreach (int uid in ids)
        {
            string nick = Convert.ToString(Scalar("SELECT NickName FROM dbo.Sys_Users_Detail WHERE UserID=@id", "@id", uid));
            using (var con = new SqlConnection(Cs))
            using (var cmd = new SqlCommand("dbo.SP_Admin_SendUserItem", con))
            {
                cmd.CommandType = CommandType.StoredProcedure;
                AddArgs(cmd, new object[] {
                    "@ItemID", 0, "@UserID", 0, "@TemplateID", tpl, "@Place", -1, "@Count", Math.Max(1, PI("count", 1)),
                    "@IsJudge", true, "@Color", "", "@IsExist", true,
                    "@StrengthenLevel", PI("strengthen", 0), "@AttackCompose", PI("attack", 0), "@DefendCompose", PI("defence", 0),
                    "@LuckCompose", PI("luck", 0), "@AgilityCompose", PI("agility", 0),
                    "@IsBinds", P("binds") != "0", "@BeginDate", DateTime.Now, "@ValidDate", PI("validDate", 0), "@BagType", 0,
                    "@SenderID", 0, "@Sender", "Admin", "@ReceiverID", uid, "@Receiver", nick,
                    "@Title", P("title") == "" ? "Quà từ Admin" : P("title"), "@Content", P("content"), "@SendTime", DateTime.Now,
                    "@IsRead", false, "@IsDelR", false, "@IfDelS", false, "@IsDelete", false,
                    "@Annex1", "", "@Annex2", "", "@Gold", 0, "@Money", 0 });
                var idp = cmd.Parameters.Add("@ID", SqlDbType.Int); idp.Direction = ParameterDirection.Output;
                var r = cmd.Parameters.Add("@ret", SqlDbType.Int); r.Direction = ParameterDirection.ReturnValue;
                con.Open(); cmd.ExecuteNonQuery();
                if (r.Value != null && r.Value != DBNull.Value && (int)r.Value == 2) return Err("Không tìm thấy người nhận: " + nick);
            }
            NotifyMail(uid);
        }
        return Ok(ids.Count);
    }

    object SendMoney()
    {
        var ids = Targets(); if (ids.Count == 0) return Err("Không có người nhận hợp lệ");
        int gold = PI("gold", 0), money = PI("money", 0), gift = PI("gifttoken", 0);
        foreach (int uid in ids)
        {
            string nick = Convert.ToString(Scalar("SELECT NickName FROM dbo.Sys_Users_Detail WHERE UserID=@id", "@id", uid));
            Exec("INSERT dbo.User_Messages (Content, Gold, Money, GiftToken, Receiver, ReceiverID, Sender, SenderID, Title, IsRead, SendTime, Type, ValidDate, IsExist) VALUES (@c, @g, @m, @gt, @r, @rid, N'Admin', 0, @t, 0, GETDATE(), 51, 0, 1)",
                "@c", P("content"), "@g", gold, "@m", money, "@gt", gift, "@r", nick, "@rid", uid, "@t", P("title") == "" ? "Quà từ Admin" : P("title"));
            NotifyMail(uid);
        }
        return Ok(ids.Count);
    }

    void NotifyMail(int uid) { try { Center(delegate(ICenterLite c) { return c.MailNotice(uid); }); } catch { } }

    // ---------- templates / shop ----------
    object Templates()
    {
        string q = P("q"); int id; int.TryParse(q, out id);
        int cat = PI("cat", 0);
        return Ok(Query("SELECT TOP 300 TemplateID, Name, CategoryID, NeedSex, NeedLevel, Quality, Attack, Defence, Agility, Luck, Property1, Property2, Property3, Property4, Property5, Property6, Property7, Property8, MaxCount, CanStrengthen, CanCompose, Description, Pic FROM dbo.Shop_Goods WHERE (@q = N'' OR TemplateID=@id OR Name LIKE @like) AND (@cat = 0 OR CategoryID=@cat) ORDER BY TemplateID",
            "@q", q, "@id", id, "@like", "%" + q + "%", "@cat", cat));
    }

    static readonly string[] TplInt = { "CategoryID", "NeedSex", "NeedLevel", "Quality", "Attack", "Defence", "Agility", "Luck", "Property1", "Property2", "Property3", "Property4", "Property5", "Property6", "Property7", "Property8", "MaxCount" };

    object TemplateSave()
    {
        int id = PI("TemplateID", 0);
        if (id <= 0) return Err("TemplateID không hợp lệ");
        bool isNew = Convert.ToInt32(Scalar("SELECT COUNT(*) FROM dbo.Shop_Goods WHERE TemplateID=@id", "@id", id)) == 0;
        if (isNew) Exec("INSERT dbo.Shop_Goods (TemplateID, Name, Pic, Description, AddTime) VALUES (@id, N'', N'', N'', GETDATE())", "@id", id);
        var sb = new StringBuilder("UPDATE dbo.Shop_Goods SET Name=@Name, Description=@Description, Pic=@Pic, CanStrengthen=@cs, CanCompose=@cc");
        var args = new List<object> { "@id", id, "@Name", P("Name"), "@Description", P("Description"), "@Pic", P("Pic"), "@cs", P("CanStrengthen") == "1" || P("CanStrengthen") == "true", "@cc", P("CanCompose") == "1" || P("CanCompose") == "true" };
        foreach (string c in TplInt) { sb.Append(", ").Append(c).Append("=@").Append(c); args.Add("@" + c); args.Add(PI(c, 0)); }
        sb.Append(" WHERE TemplateID=@id");
        Exec(sb.ToString(), args.ToArray());
        return Ok(isNew ? "created" : "updated");
    }

    object Shop()
    {
        return Ok(Query("SELECT TOP 500 s.ID, s.ShopID, s.TemplateID, ISNULL(g.Name, N'?') AS Name, s.Sort, s.IsVouch, s.Label, s.AUnit, s.APrice1, s.AValue1, s.BUnit, s.BPrice1, s.BValue1, s.CUnit, s.CPrice1, s.CValue1 FROM dbo.Shop s LEFT JOIN dbo.Shop_Goods g ON g.TemplateID=s.TemplateID WHERE @shop = 0 OR s.ShopID=@shop ORDER BY s.ShopID, s.Sort, s.ID",
            "@shop", PI("shopId", 0)));
    }

    static readonly string[] ShopInt = { "ShopID", "TemplateID", "Sort", "IsVouch", "Label", "AUnit", "APrice1", "AValue1", "BUnit", "BPrice1", "BValue1", "CUnit", "CPrice1", "CValue1" };

    object ShopSave()
    {
        int id = PI("ID", 0);
        if (Convert.ToInt32(Scalar("SELECT COUNT(*) FROM dbo.Shop_Goods WHERE TemplateID=@t", "@t", PI("TemplateID", 0))) == 0) return Err("TemplateID không tồn tại");
        var args = new List<object>();
        foreach (string c in ShopInt) { args.Add("@" + c); args.Add(PI(c, 0)); }
        if (id <= 0)
        {
            id = Convert.ToInt32(Scalar("DECLARE @nid INT = (SELECT ISNULL(MAX(ID),0)+1 FROM dbo.Shop); INSERT dbo.Shop (ID, ShopID, GroupID, TemplateID, BuyType, IsContinue, IsBind, Sort, IsVouch, Label, Beat, AUnit, APrice1, AValue1, BUnit, BPrice1, BValue1, CUnit, CPrice1, CValue1) VALUES (@nid, @ShopID, 1, @TemplateID, 0, 1, 0, @Sort, @IsVouch, @Label, 0, @AUnit, @APrice1, @AValue1, @BUnit, @BPrice1, @BValue1, @CUnit, @CPrice1, @CValue1); SELECT @nid;", args.ToArray()));
        }
        else
        {
            args.Add("@ID"); args.Add(id);
            Exec("UPDATE dbo.Shop SET ShopID=@ShopID, TemplateID=@TemplateID, Sort=@Sort, IsVouch=@IsVouch, Label=@Label, AUnit=@AUnit, APrice1=@APrice1, AValue1=@AValue1, BUnit=@BUnit, BPrice1=@BPrice1, BValue1=@BValue1, CUnit=@CUnit, CPrice1=@CPrice1, CValue1=@CValue1 WHERE ID=@ID", args.ToArray());
        }
        return Ok(id);
    }

    // ---------- config / servers / codes ----------
    object ConfigSave()
    {
        string name = P("Name");
        if (name == "") return Err("Thiếu tên");
        if (P("delete") == "1") return Ok(Exec("DELETE FROM dbo.Server_Config WHERE Name=@n", "@n", name));
        Exec("IF EXISTS (SELECT 1 FROM dbo.Server_Config WHERE Name=@n) UPDATE dbo.Server_Config SET Value=@v WHERE Name=@n ELSE INSERT dbo.Server_Config (Name, Value) VALUES (@n, @v)", "@n", name, "@v", P("Value"));
        return Ok(null);
    }

    object ServerSave()
    {
        Exec("UPDATE dbo.Server_List SET Name=@name, IP=@ip, Port=@port, State=@state, Total=@total, Room=@room, MustLevel=@ml, LowestLevel=@ll, Remark=@remark WHERE ID=@id",
            "@name", P("Name"), "@ip", P("IP"), "@port", PI("Port", 9200), "@state", PI("State", 1), "@total", PI("Total", 2000), "@room", PI("Room", 0),
            "@ml", PI("MustLevel", 0), "@ll", PI("LowestLevel", 0), "@remark", P("Remark"), "@id", PI("ID", 0));
        try { Center(delegate(ICenterLite c) { return c.ReLoadServerList(); }); } catch { }
        return Ok(null);
    }

    object CodesGen()
    {
        int active = PI("id", 0), n = Math.Min(1000, Math.Max(1, PI("count", 10)));
        string prefix = Regex.Replace(P("prefix").ToUpper(), "[^A-Z0-9]", "");
        if (Convert.ToInt32(Scalar("SELECT COUNT(*) FROM dbo.Active WHERE ActiveID=@id", "@id", active)) == 0) return Err("ActiveID không tồn tại");
        const string chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        var rng = RandomNumberGenerator.Create();
        var list = new List<string>();
        byte[] b = new byte[10];
        for (int i = 0; i < n; i++)
        {
            rng.GetBytes(b);
            var sb = new StringBuilder(prefix);
            foreach (byte x in b) sb.Append(chars[x % chars.Length]);
            string code = sb.ToString();
            Exec("INSERT dbo.Active_Number (AwardID, ActiveID, PullDown, UserID, GetDate) VALUES (@c, @a, 0, 0, GETDATE())", "@c", code, "@a", active);
            list.Add(code);
        }
        return Ok(list);
    }

    object RawSql()
    {
        // read-only query box for debugging (SELECT only)
        string sql = P("sql");
        if (!Regex.IsMatch(sql, "^\\s*select\\b", RegexOptions.IgnoreCase) || Regex.IsMatch(sql, "\\b(insert|update|delete|drop|alter|exec|execute|truncate|merge|create|grant|into)\\b", RegexOptions.IgnoreCase))
            return Err("Chỉ cho phép câu SELECT");
        return Ok(Query(sql));
    }

    // ---------- helpers ----------
    static object Ok(object data) { var d = new Dictionary<string, object>(); d["ok"] = true; d["data"] = data; return d; }
    static object Err(string msg) { var d = new Dictionary<string, object>(); d["ok"] = false; d["error"] = msg; return d; }

    static string Md5(string s)
    {
        using (var md5 = MD5.Create())
        {
            var sb = new StringBuilder();
            foreach (byte b in md5.ComputeHash(Encoding.UTF8.GetBytes(s))) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }

    static void AddArgs(SqlCommand cmd, object[] args)
    {
        for (int i = 0; i + 1 < args.Length; i += 2) cmd.Parameters.AddWithValue((string)args[i], args[i + 1] ?? DBNull.Value);
    }

    static List<Dictionary<string, object>> Query(string sql, params object[] args)
    {
        var list = new List<Dictionary<string, object>>();
        using (var con = new SqlConnection(Cs))
        using (var cmd = new SqlCommand(sql, con))
        {
            AddArgs(cmd, args); con.Open();
            using (var r = cmd.ExecuteReader())
            {
                while (r.Read() && list.Count < 2000)
                {
                    var row = new Dictionary<string, object>();
                    for (int i = 0; i < r.FieldCount; i++)
                    {
                        object v = r.IsDBNull(i) ? null : r.GetValue(i);
                        if (v is DateTime) v = ((DateTime)v).ToString("yyyy-MM-dd HH:mm:ss");
                        row[r.GetName(i)] = v;
                    }
                    list.Add(row);
                }
            }
        }
        return list;
    }

    static object Scalar(string sql, params object[] args)
    {
        using (var con = new SqlConnection(Cs))
        using (var cmd = new SqlCommand(sql, con)) { AddArgs(cmd, args); con.Open(); return cmd.ExecuteScalar(); }
    }

    static int Exec(string sql, params object[] args)
    {
        using (var con = new SqlConnection(Cs))
        using (var cmd = new SqlCommand(sql, con)) { AddArgs(cmd, args); con.Open(); return cmd.ExecuteNonQuery(); }
    }

    static void ExecSp(string sp, params object[] args)
    {
        using (var con = new SqlConnection(Cs))
        using (var cmd = new SqlCommand(sp, con))
        {
            cmd.CommandType = CommandType.StoredProcedure;
            AddArgs(cmd, args); con.Open(); cmd.ExecuteNonQuery();
        }
    }

    delegate bool CenterCall(ICenterLite c);

    static bool Center(CenterCall call)
    {
        var binding = new NetTcpBinding(SecurityMode.None);
        binding.OpenTimeout = binding.SendTimeout = TimeSpan.FromSeconds(5);
        var f = new ChannelFactory<ICenterLite>(binding, new EndpointAddress(ConfigurationManager.AppSettings["CenterWcf"]));
        try
        {
            var ch = f.CreateChannel();
            bool r = call(ch);
            ((IClientChannel)ch).Close();
            return r;
        }
        finally { try { f.Close(); } catch { f.Abort(); } }
    }
}
