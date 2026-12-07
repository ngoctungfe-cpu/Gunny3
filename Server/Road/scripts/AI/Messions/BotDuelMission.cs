using System;
using System.Collections.Generic;
using Game.Logic.AI;
using Game.Logic.Phy.Object;
using Game.Logic;

namespace GameServerScript.AI.Messions
{
    public class BotDuelMission : AMissionControl
    {
        private SimpleBoss m_bot;
        private int botID = 9901;

        public override int CalculateScoreGrade(int score)
        {
            base.CalculateScoreGrade(score);
            if (score > 900) return 3;
            if (score > 825) return 2;
            if (score > 725) return 1;
            return 0;
        }

        public override void OnPrepareNewSession()
        {
            base.OnPrepareNewSession();
            Game.AddLoadingFile(1, "bombs/61.swf", "tank.resource.bombs.Bomb61");
            int[] resources = { botID };
            Game.LoadResources(resources);
            Game.LoadNpcGameOverResources(resources);
            Game.SetMap(1076);
        }

        public override void OnStartGame()
        {
            base.OnStartGame();
            m_bot = Game.CreateBoss(botID, 750, 668, -1, 1);
            m_bot.FallFrom(750, 640, "fall", 0, 2, 1000);
            m_bot.Say("Vào đây đấu tay đôi nào!", 0, 2000);
        }

        public override bool CanGameOver()
        {
            base.CanGameOver();
            if (Game.TurnIndex > Game.MissionInfo.TotalTurn - 1) return true;
            return m_bot != null && !m_bot.IsLiving;
        }

        public override int UpdateUIData()
        {
            if (m_bot == null) return 0;
            if (!m_bot.IsLiving) return 1;
            return base.UpdateUIData();
        }

        public override void OnGameOver()
        {
            base.OnGameOver();
            Game.IsWin = m_bot != null && !m_bot.IsLiving;
        }
    }
}
