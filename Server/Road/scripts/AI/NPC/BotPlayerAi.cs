using System;
using System.Collections.Generic;
using Game.Logic.AI;
using Game.Logic.Phy.Object;
using Game.Logic;
using Game.Logic.Actions;

namespace GameServerScript.AI.NPC
{
    // Bot tập bắn: mỗi lượt đi về phía người chơi gần nhất rồi bắn
    public class BotPlayerAi : ABrain
    {
        private Player m_target;

        private static string[] ShootChat = new string[]{
            "Ăn đạn nè!",
            "Né đi!",
            "Lần này trúng chắc!"
        };

        public override void OnBeginSelfTurn() { base.OnBeginSelfTurn(); }

        public override void OnBeginNewTurn()
        {
            base.OnBeginNewTurn();
            Body.CurrentDamagePlus = 1;
            Body.CurrentShootMinus = 1;
        }

        public override void OnCreated() { base.OnCreated(); }

        public override void OnStartAttacking()
        {
            base.OnStartAttacking();
            m_target = Game.FindNearestPlayer(Body.X, Body.Y);
            if (m_target == null) return;

            Body.Direction = m_target.X < Body.X ? -1 : 1;
            int dist = Math.Abs(m_target.X - Body.X);
            if (dist > 500)
            {
                // đi lại gần một chút (tối đa 150px)
                int step = Game.Random.Next(60, 150);
                int dest = Body.X + (m_target.X < Body.X ? -step : step);
                Body.MoveTo(dest, Body.Y, "walk", 1000, new LivingCallBack(Fire));
            }
            else
            {
                Fire();
            }
        }

        private void Fire()
        {
            if (m_target == null || !m_target.IsLiving)
                m_target = Game.FindNearestPlayer(Body.X, Body.Y);
            if (m_target == null) return;

            Body.Direction = m_target.X < Body.X ? -1 : 1;
            Body.Say(ShootChat[Game.Random.Next(0, ShootChat.Length)], 1, 0);
            // lệch ngẫu nhiên để bot không bắn trúng 100%
            int miss = Game.Random.Next(-60, 60);
            if (Body.ShootPoint(m_target.X + miss, m_target.Y, 61, 1000, 10000, 1, 1, 2300))
            {
                Body.PlayMovie("beat2", 1500, 0);
            }
        }

        public override void OnStopAttacking() { base.OnStopAttacking(); }
    }
}
