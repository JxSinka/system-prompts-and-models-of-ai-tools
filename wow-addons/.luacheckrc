std = "lua51"
max_line_length = 160
self = false
unused_args = false
globals = { "SuffixFlipDB", "SLASH_SUFFIXFLIP1", "SLASH_SUFFIXFLIP2", "SlashCmdList", "AuctionHouseFrame" }
read_globals = {
    "CreateFrame", "C_AuctionHouse", "C_Container", "C_Item", "C_Timer", "ChatFrameUtil", "IsLoggedIn", "StaticPopup_Hide", "Enum", "GameTooltip", "ItemRefTooltip", "GetBuildInfo",
    "GetInboxInvoiceInfo", "GetMoney", "GetRealmName", "GetTime", "hooksecurefunc", "ItemLocation", "LibStub", "MerchantFrame",
    "NUM_BAG_SLOTS", "NUM_TOTAL_EQUIPPED_BAG_SLOTS", "PanelTemplates_DeselectTab", "PanelTemplates_SelectTab",
    "PanelTemplates_TabResize", "TSM_API", "TakeInboxMoney", "AutoLootMailItem", "TooltipDataProcessor", "UnitFactionGroup",
    "UnitGUID", "date", "time",
}
files["tests"] = { std = "+lua51", globals = { "_G" }, max_line_length = 200, unused = false }
