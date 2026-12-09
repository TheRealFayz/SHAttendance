-------------------------------------------------------------------------------
-- SHAttendance minimap button. Left-click opens the window, right-click and
-- drag moves it around the minimap. The logo does its quick spin on the same
-- beat as the window logo, but the ring stays still here.
-------------------------------------------------------------------------------
local S = SHAttendance

S.Try("Minimap.lua", function()

local button = CreateFrame("Button", "SHAttendanceMinimapButton", Minimap)
button:SetWidth(31); button:SetHeight(31)   -- the usual size, so button bars treat it like the rest
button:SetFrameStrata("MEDIUM")
button:SetFrameLevel(8)
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

local icon = button:CreateTexture(nil, "ARTWORK")
icon:SetWidth(28); icon:SetHeight(28)
icon:SetPoint("CENTER", button, "CENTER", 0, 0)
icon:SetTexture(S.MEDIA .. "Logo")
S.Tint(icon)
S.AddSpin(icon, button, "logo")

local ring = button:CreateTexture(nil, "OVERLAY")
ring:SetAllPoints(icon)
ring:SetTexture(S.MEDIA .. "LogoRing")
S.Tint(ring)
S.SetSpinAngle(ring, 0)

function S.UpdateMinimapButton()
	local db = S.db or {}
	local angle = math.rad(db.minimapPos or 200)
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * 80, math.sin(angle) * 80)
	if db.minimapHidden then button:Hide() else button:Show() end
end

button:RegisterForClicks("LeftButtonUp")
button:SetScript("OnClick", function() S.UI.Toggle() end)

-- the hover display: the raid night going now and the loot rule
button:SetScript("OnEnter", function()
	GameTooltip:SetOwner(this, "ANCHOR_LEFT")
	GameTooltip:SetText("SHAttendance")
	if S.db then
		local night, raid = S.ActiveNight()
		if night then
			GameTooltip:AddLine("Tracking " .. raid, .25, 1, .25)
			GameTooltip:AddLine(S.NightSize(night) .. " present since " .. date("%H:%M", night.t), 1, 1, 1)
		else
			GameTooltip:AddLine("No raid night going", .6, .6, .6)
		end
		GameTooltip:AddLine(" ")
		local th, limit = S.Threshold(), S.ResetLimit()
		if th then
			GameTooltip:AddLine("Loot needs " .. th .. " raids attended", 1, .82, 0)
		else
			GameTooltip:AddLine("No loot requirement", 1, .82, 0)
		end
		if limit then
			GameTooltip:AddLine("Count resets after " .. limit .. " missed in a row", 1, .82, 0)
		end
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Click to open", .6, .6, .6)
	GameTooltip:AddLine("Right-click and drag to move", .6, .6, .6)
	GameTooltip:Show()
end)
button:SetScript("OnLeave", function() GameTooltip:Hide() end)

button:RegisterForDrag("RightButton")
button:SetScript("OnDragStart", function()
	this:SetScript("OnUpdate", function()
		local mx, my = Minimap:GetCenter()
		local px, py = GetCursorPosition()
		local scale = Minimap:GetEffectiveScale()
		px, py = px / scale, py / scale
		S.db.minimapPos = math.deg(math.atan2(py - my, px - mx))
		S.UpdateMinimapButton()
	end)
end)
button:SetScript("OnDragStop", function() this:SetScript("OnUpdate", nil) end)

S.On("PLAYER_LOGIN", function() S.UpdateMinimapButton() end)

end)
