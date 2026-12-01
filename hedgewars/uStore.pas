(*
 * Hedgewars, a free turn based strategy game
 * Copyright (c) 2004-2015 Andrey Korotaev <unC0Rr@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; version 2 of the License
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *)

{$INCLUDE "options.inc"}
{$IF GLunit = GL}{$DEFINE GLunit:=GL,GLext}{$ENDIF}

unit uStore;
interface
uses SysUtils, uConsts, SDLh, GLunit, uTypes, uLandTexture, uCaptions, uChat;

procedure initModule;
procedure freeModule;

procedure LoadFonts();
procedure StoreLoad(reload: boolean);
procedure StoreRelease(reload: boolean);
procedure ReloadDpiResources();
procedure RenderHealth(var Hedgehog: THedgehog);
function makeHealthBarTexture(w, h, Color: Longword): PTexture;
procedure AddProgress;
procedure FinishProgress;
procedure LoadFont(font: THWFont);
function  LoadImage(const filename: shortstring; imageFlags: LongInt): PSDL_Surface;

// loads an image from the games data files
function  LoadDataImage(const path: TPathType; const filename: shortstring; imageFlags: LongInt): PSDL_Surface;
// like LoadDataImage but uses altPath as fallback-path if file not found/loadable in path
function  LoadDataImageAltPath(const path, altPath: TPathType; const filename: shortstring; imageFlags: LongInt): PSDL_Surface;
// like LoadDataImageAltPath, trying @2x variant first when HiDPI scaling is active
function  LoadDataImageHiDpi(const path, altPath: TPathType; const filename: shortstring; imageFlags: LongInt; allowHiDpi: boolean; var loadedScale: Byte): PSDL_Surface;
// like LoadDataImage but uses altFile as fallback-filename if file cannot be loaded
function  LoadDataImageAltFile(const path: TPathType; const filename, altFile: shortstring; imageFlags: LongInt): PSDL_Surface;

procedure LoadHedgehogHat(var HH: THedgehog; newHat: shortstring);
procedure LoadHedgehogHat2(var HH: THedgehog; newHat: shortstring; allowSurfReuse: boolean);

procedure LoadDefaultClanColors(s: shortstring);

procedure InitZoom(zoom: real);

procedure SetupOpenGL;
procedure UpdateScreenSizeFromWindow;
function  RenderHelpWindow(caption, subcaption, description, extra: ansistring; extracolor: LongInt; iconsurf: PSDL_Surface; iconrect: PSDL_Rect): PTexture;
procedure RenderWeaponTooltip(atype: TAmmoType);
procedure ShowWeaponTooltip(x, y: LongInt);
procedure MakeCrossHairs;
{$IFDEF USE_VIDEO_RECORDING}
procedure InitOffscreenOpenGL;
{$ENDIF}

procedure WarpMouse(x, y: Word); 
procedure SwapBuffers; {$IFDEF USE_VIDEO_RECORDING}cdecl{$ELSE}inline{$ENDIF};
procedure SetSkyColor(r, g, b: real);

implementation
uses uMisc, uConsole, uVariables, uUtils, uTextures, uRender, uRenderUtils,
     uCommands, uPhysFSLayer, uDebug, uLocale, uInputHandler, adler32
    {$IFDEF APPLE}{$IFNDEF PAS2C}, Math{$ENDIF}{$ENDIF}
    {$IFDEF USE_CONTEXT_RESTORE}, uWorld{$ENDIF};

//type TGPUVendor = (gvUnknown, gvNVIDIA, gvATI, gvIntel, gvApple);

var 
    squaresize : LongInt;
    numsquares : LongInt;
    ProgrTex: PTexture;
    LoadingText: PTexture;

    prevHat: shortstring;
    tmpHatSurf: PSDL_Surface;
    SpriteScale: array[TSprite] of Byte;

const
    cHHFileName = 'Hedgehog';
    cCHFileName = 'Crosshair';

procedure freeTmpHatSurf();
begin
    if tmpHatSurf = nil then exit;
    SDL_FreeSurface(tmpHatSurf);
    tmpHatSurf:= nil;
    prevHat:= 'NoHat';
end;

procedure InitZoom(zoom: real);
begin
    SetScale(zoom);
    // make sure view limits are updated
    // because SetScale() doesn't do it, if zoom=cScaleFactor
    updateViewLimits();
end;

function WriteInRect(Surface: PSDL_Surface; X, Y: LongInt; Color: LongWord; Font: THWFont; s: PChar): TSDL_Rect;
var w, h, border, pad: LongInt;
    tmpsurf: PSDL_Surface;
    clr: TSDL_Color;
    finalRect: TSDL_Rect;
begin
w:= 0; h:= 0; // avoid compiler hints
border:= max(2, round(cFontBorder * cDpiScale));
pad:= max(1, round(2 * cDpiScale));
TTF_SizeUTF8(Fontz[Font].Handle, s, @w, @h);
finalRect.x:= X + border + pad;
finalRect.y:= Y + border;
finalRect.w:= w + border * 2 + pad * 2;
finalRect.h:= h + border * 2;
clr.r:= Color shr 16;
clr.g:= (Color shr 8) and $FF;
clr.b:= Color and $FF;
clr.a:= $FF;
tmpsurf:= TTF_RenderUTF8_Blended(Fontz[Font].Handle, s, clr);
if tmpsurf = nil then exit(finalRect);
tmpsurf:= doSurfaceConversion(tmpsurf);

if tmpsurf <> nil then
begin
    SDL_UpperBlit(tmpsurf, nil, Surface, @finalRect);
    SDL_FreeSurface(tmpsurf);
    finalRect.x:= X;
    finalRect.y:= Y;
    finalRect.w:= w + border * 2 + pad * 2;
    finalRect.h:= h + border * 2;
end;

WriteInRect:= finalRect
end;

procedure MakeCrossHairs;
var tmpsurf: PSDL_Surface;
    sprScale: Byte;
begin
    sprScale:= 1;
    tmpsurf:= LoadDataImageHiDpi(ptGraphics, ptNone, cCHFileName, ifAlpha or ifCritical, true, sprScale);

    CrosshairTexture:= Surface2TexScaled(tmpsurf, false, sprScale);

    SDL_FreeSurface(tmpsurf)
end;

function makeHealthBarTexture(w, h, Color: Longword): PTexture;
var
    rr: TSDL_Rect;
    texsurf: PSDL_Surface;
    sw, sh, border: LongInt;
begin
    border:= max(2, round(cFontBorder * cDpiScale));
    sw:= max(border * 2 + 2, round(w * cDpiScale));
    sh:= max(border * 2 + 2, round(h * cDpiScale));
    rr.x:= 0;
    rr.y:= 0;
    rr.w:= sw;
    rr.h:= sh;

    texsurf:= SDL_CreateRGBSurface(SDL_SWSURFACE, sw, sh, 32, RMask, GMask, BMask, AMask);
    if not checkFails(texsurf <> nil, errmsgCreateSurface, true) then
        checkFails(SDL_SetColorKey(texsurf, SDL_TRUE, 0) = 0, errmsgTransparentSet, true);

    if not allOK then exit(nil);

    DrawRoundRectScaled(@rr, cWhiteColor, cNearBlackColor, texsurf, true, border);

    rr.x:= border;
    rr.y:= border;
    rr.w:= sw - border * 2;
    rr.h:= sh - border * 2;

    DrawRoundRectScaled(@rr, Color, Color, texsurf, false, border);
    makeHealthBarTexture:= Surface2TexScaled(texsurf, true, cDpiScale);
    SDL_FreeSurface(texsurf);
end;

procedure WriteNames(Font: THWFont);
var t: LongInt;
    i, maxLevel: LongInt;
    r, cr: TSDL_Rect;
    drY: LongInt;
    texsurf, flagsurf, iconsurf: PSDL_Surface;
    foundBot: boolean;
    year, month, md : word;
    flagScale: Byte;
    flagTexScale: GLfloat;
    flagSurfSize, flagBoxW, flagBoxH, flagW, flagH, flagBorder, cornerSize: LongInt;
    cornerColor: LongWord;
begin
if cOnlyStats then exit;
r.x:= 0;
r.y:= 0;
drY:= - 4;
{$IFNDEF PAS2C}
DecodeDate(Date, year, month, md);
{$ELSE}
year:= 0;
month:= 0;
md:= 0;
{$ENDIF}
for t:= 0 to Pred(TeamsCount) do
    with TeamsArray[t]^ do
        begin
        FreeAndNilTexture(NameTagTex);
        if ExtDriven then
             NameTagTex:= RenderStringTexLim(ansistring(TeamName), Clan^.Color, Font, cTeamHealthWidth)
        else NameTagTex:= RenderStringTex(ansistring(TeamName), Clan^.Color, Font);
        FreeAndNilTexture(OwnerTex);
        if length(Owner) > 0 then
            if ExtDriven then
                 OwnerTex:= RenderStringTexLim(ansistring(Owner), Clan^.Color, Font, cTeamHealthWidth)
            else OwnerTex:= RenderStringTex(ansistring(Owner), Clan^.Color, Font);

        // overwrite flag for cpu teams and keep players from using it
        foundBot:= false;
        maxLevel:= -1;
        for i:= 0 to cMaxHHIndex do
            with Hedgehogs[i] do
                if (Gear <> nil) and (BotLevel > 0) then
                    begin
                    foundBot:= true;
                    // initially was going to do the highest botlevel of the team, but for now, just apply if entire team has same bot level
                    if maxLevel = -1 then maxLevel:= BotLevel
                    else if (maxLevel > 0) and (maxLevel <> BotLevel) then maxLevel:= 0;
                    //if (maxLevel > 0) and (BotLevel < maxLevel) then maxLevel:= BotLevel
                    end
                else if Gear <> nil then  maxLevel:= 0;

        if foundBot then
            begin
            // disabled the plain flag - I think it looks ok even w/ full bars obscuring CPU
            //if (maxLevel > 0) and (maxLevel < 3) then Flag:= 'cpu_plain' else
            Flag:= 'cpu'
            end
        else if (Flag = 'cpu') or (Flag = 'cpu_plain') then
                Flag:= 'hedgewars';

        flagScale:= 1;
        flagsurf:= LoadDataImageHiDpi(ptFlags, ptNone, Flag, ifNone, true, flagScale);
        if (flagsurf = nil) and (Flag <> 'hedgewars') then
            flagsurf:= LoadDataImageHiDpi(ptFlags, ptNone, 'hedgewars', ifNone, true, flagScale);

        if cDpiScale > flagScale then
            flagTexScale:= cDpiScale
        else
            flagTexScale:= flagScale;

        flagBorder:= max(2, round(cFontBorder * flagTexScale));
        flagSurfSize:= max(32, round(32 * flagTexScale));
        flagBoxW:= max(26, round(26 * flagTexScale));
        flagBoxH:= max(19, round(19 * flagTexScale));
        flagW:= flagBoxW - flagBorder * 2;
        flagH:= flagBoxH - flagBorder * 2;

        texsurf:= SDL_CreateRGBSurface(SDL_SWSURFACE, flagSurfSize, flagSurfSize, 32, RMask, GMask, BMask, AMask);
        if not checkFails(texsurf <> nil, errmsgCreateSurface, true) then
            checkFails(SDL_SetColorKey(texsurf, SDL_TRUE, 0) = 0, errmsgTransparentSet, true);
        if not allOK then exit;

        r.x:= 0;
        r.y:= 0;
        r.w:= flagBoxW;
        r.h:= flagBoxH;
        DrawRoundRectScaled(@r, cWhiteColor, cNearBlackColor, texsurf, true, flagBorder);

        if not checkFails(flagsurf <> nil, 'Failed to load flag "' + Flag + '" as well as the default flag', true) then
        begin
            copyToXYScaled(flagsurf, texsurf, flagBorder, flagBorder, flagW, flagH);
            case maxLevel of
                1: copyToXYFromRectScaled(SpritesData[sprBotlevels].Surface, texsurf,
                        0, 0, SpritesData[sprBotlevels].Surface^.w, SpritesData[sprBotlevels].Surface^.h,
                        flagBorder, flagBorder, flagW, flagH);
                2: copyToXYFromRectScaled(SpritesData[sprBotlevels].Surface, texsurf,
                        5, 2, 17, 13,
                        flagBorder + round(5 * flagTexScale), flagBorder + round(2 * flagTexScale),
                        round(17 * flagTexScale), round(13 * flagTexScale));
                3: copyToXYFromRectScaled(SpritesData[sprBotlevels].Surface, texsurf,
                        9, 5, 13, 10,
                        flagBorder + round(9 * flagTexScale), flagBorder + round(5 * flagTexScale),
                        round(13 * flagTexScale), round(10 * flagTexScale));
                4: copyToXYFromRectScaled(SpritesData[sprBotlevels].Surface, texsurf,
                        13, 9, 9, 6,
                        flagBorder + round(13 * flagTexScale), flagBorder + round(9 * flagTexScale),
                        round(9 * flagTexScale), round(6 * flagTexScale));
                5: copyToXYFromRectScaled(SpritesData[sprBotlevels].Surface, texsurf,
                        17, 11, 5, 4,
                        flagBorder + round(17 * flagTexScale), flagBorder + round(11 * flagTexScale),
                        round(5 * flagTexScale), round(4 * flagTexScale));
                end;

            SDL_FreeSurface(flagsurf);
            flagsurf:= nil;
        end;

        // restore black border pixels inside the rounded corners of the flag
        cornerSize:= max(1, flagBorder div 2);
        cornerColor:= SDL_MapRGB(texsurf^.format, cNearBlackColor shr 16, cNearBlackColor shr 8, cNearBlackColor and $FF);
        cr.w:= cornerSize;
        cr.h:= cornerSize;
        cr.x:= flagBorder;
        cr.y:= flagBorder;
        SDL_FillRect(texsurf, @cr, cornerColor);
        cr.x:= flagBorder + flagW - cornerSize;
        cr.y:= flagBorder;
        SDL_FillRect(texsurf, @cr, cornerColor);
        cr.x:= flagBorder;
        cr.y:= flagBorder + flagH - cornerSize;
        SDL_FillRect(texsurf, @cr, cornerColor);
        cr.x:= flagBorder + flagW - cornerSize;
        cr.y:= flagBorder + flagH - cornerSize;
        SDL_FillRect(texsurf, @cr, cornerColor);

        FreeAndNilTexture(FlagTex);
        FlagTex:= Surface2TexScaled(texsurf, true, flagTexScale);
        SDL_FreeSurface(texsurf);
        texsurf:= nil;

        if not allOK then exit;

        FreeAndNilTexture(AIKillsTex);
        AIKillsTex := RenderStringTex(ansistring(inttostr(stats.AIKills)), Clan^.Color, fnt16);
        FreeAndNilTexture(LuaTeamValueTex);
        LuaTeamValueTex := RenderStringTex(LuaTeamValue, Clan^.Color, fnt16);

        dec(drY, 19 + 2);
        DrawHealthY:= drY;
        for i:= 0 to cMaxHHIndex do
            with Hedgehogs[i] do
                if Gear <> nil then
                    begin
                    FreeAndNilTexture(NameTagTex);
                    if ExtDriven then
                         NameTagTex:= RenderStringTexLim(ansistring(Name), Clan^.Color, fnt16, cTeamHealthWidth)
                    else NameTagTex:= RenderStringTex(ansistring(Name), Clan^.Color, fnt16);
                    if cHolidaySilliness then
                        begin
                        // Special hats on special days
                        if Hat = 'NoHat' then
                            begin
                            if (month = 4) and (md = 20) then
                                Hat := 'eastertop'   // Easter
                            else if (month = 12) and ((md = 24) or (md = 25) or (md = 26)) then
                                Hat := 'Santa'       // Christmas Eve/Christmas/Boxing Day
                            else if (month = 10) and (md = 31) then
                                Hat := 'fr_pumpkin'; // Halloween/Hedgewars' birthday
                            end;
                        if (month = 4) and (md = 1) then
                            begin
                            AprilOne:= true;
                            Hat := 'fr_tomato'; // avoid promoting violence to hedgehogs. see https://hedgewars.org/node/5818
                            end;
                        end;

                    if Hat <> 'NoHat' then
                        begin
                        if (Length(Hat) > 39) and (Copy(Hat,1,8) = 'Reserved') and (Copy(Hat,9,32) = PlayerHash) then
                            LoadHedgehogHat2(Hedgehogs[i], 'Reserved/' + Copy(Hat,9,Length(Hat)-8), true)
                        else
                            LoadHedgehogHat2(Hedgehogs[i], Hat, true);
                        end
                    end;
        end;

    freeTmpHatSurf();

    if MissionIcons = nil then
        MissionIcons:= LoadDataImage(ptGraphics, 'missions', ifCritical);
    r.w:= max(8, round(28 * cDpiScale));
    r.h:= r.w;
    iconsurf:= SDL_CreateRGBSurface(SDL_SWSURFACE, r.w, r.h, 32, RMask, GMask, BMask, AMask);
    if iconsurf <> nil then
        begin
        r.x:= 0;
        r.y:= 0;
        DrawRoundRectScaled(@r, cWhiteColor, cNearBlackColor, iconsurf, true, max(2, round(cFontBorder * cDpiScale)));
        FreeAndNilTexture(ropeIconTex);
        ropeIconTex:= Surface2TexScaled(iconsurf, false, cDpiScale);
        SDL_FreeSurface(iconsurf);
        iconsurf:= nil;
        end;


for t:= 0 to Pred(ClansCount) do
    with ClansArray[t]^ do
        begin
        FreeAndNilTexture(HealthTex);
        HealthTex:= makeHealthBarTexture(cTeamHealthWidth + 5, cTeamHealthHeight, Color);
        end;

FreeAndNilTexture(GenericHealthTexture);
GenericHealthTexture:= makeHealthBarTexture(cTeamHealthWidth + 5, cTeamHealthHeight, cWhiteColor)
end;


procedure InitHealth;
var i, t: LongInt;
begin
for t:= 0 to Pred(TeamsCount) do
    if TeamsArray[t] <> nil then
        with TeamsArray[t]^ do
            begin
            for i:= 0 to cMaxHHIndex do
                if Hedgehogs[i].Gear <> nil then
                    RenderHealth(Hedgehogs[i]);
            end
end;

procedure LoadGraves;
var t: LongInt;
    texsurf: PSDL_Surface;
begin
for t:= 0 to Pred(TeamsCount) do
    if TeamsArray[t] <> nil then
        with TeamsArray[t]^ do
            begin
            if GraveName = '' then
                GraveName:= 'Statue';
            texsurf:= LoadDataImageAltFile(ptGraves, GraveName, 'Statue', ifCritical or ifColorKey);
            GraveTex:= Surface2Tex(texsurf, false);
            SDL_FreeSurface(texsurf)
            end
end;

procedure LoadFont(font: THWFont);
var s: shortstring;
begin
    with Fontz[font] do
        begin
        if Handle <> nil then
            begin
            TTF_CloseFont(Handle);
            Handle:= nil;
            end;
        if (font <> fntChat) and (font <> CJKfntChat) then
            Height:= max(1, round(FontzInit[font].Height * cDpiScale));
        s:= cPathz[ptFonts] + '/' + Name;
        WriteToConsole(msgLoading + s + ' (' + inttostr(Height) + 'pt)... ');
        Handle:= TTF_OpenFontRW(rwopsOpenRead(s), true, Height);
        if SDLCheck(Handle <> nil, 'TTF_OpenFontRW', true) then exit;
        TTF_SetFontStyle(Handle, style);
        WriteLnToConsole(msgOK)
        end;
end;

procedure LoadFonts();
var fi: THWFont;
begin
AddFileLog('LoadFonts();');

if (not cOnlyStats) then
    for fi:= Low(THWFont) to High(THWFont) do
        begin
        LoadFont(fi);
        end;
end;

procedure StoreLoad(reload: boolean);
var ii: TSprite;
    ai: TAmmoType;
    tmpsurf, tmpoverlay: PSDL_Surface;
    i, imflags: LongInt;
    sprScale: Byte;
    keyConfirm, keyQuit: shortstring;
begin
AddFileLog('StoreLoad()');

if not cOnlyStats then
    begin
    MakeCrossHairs;
    LoadGraves;
{$IFDEF IPHONEOS}
    tmpHatSurf:= LoadDataImage(ptHats, 'chef', ifNone);
{$ELSE}
    tmpHatSurf:= LoadDataImage(ptHats, 'Reserved/chef', ifNone);
{$ENDIF}
    ChefHatTexture:= Surface2Tex(tmpHatSurf, true);
    freeTmpHatSurf();
    end;

if not reload then
    AddProgress;

for ii:= Low(TSprite) to High(TSprite) do
    with SpritesData[ii] do
        // FIXME - add a sprite attribute to match on rq flags?
        if (((cReducedQuality and (rqNoBackground or rqLowRes)) = 0) or   // why rqLowRes?
                (not (ii in [sprSky, sprSkyL, sprSkyR, sprHorizont, sprHorizontL, sprHorizontR])))
           and (((cReducedQuality and rqPlainSplash) = 0) or ((not (ii in [sprSplash, sprDroplet, sprSDSplash, sprSDDroplet]))))
           and (((cReducedQuality and rqKillFlakes) = 0) or cSnow or ((not (ii in [sprFlake, sprSDFlake]))))
           and ((cCloudsNumber > 0) or (ii <> sprCloud))
           and ((vobCount > 0) or (ii <> sprFlake))
           and (savesurf or (not cOnlyStats)) // in stats-only only load those which are needed later
           and allOK
            then
            begin
            if reload then
                begin
                tmpsurf:= Surface;
                sprScale:= SpriteScale[ii];
                end
            else
                begin
                imflags := (ifAlpha or ifColorKey);

                // these sprites are optional
                if critical then 
                    imflags := (imflags or ifCritical);

                // load the image (never load @2x for checksummed or CPU-retained surfaces)
                sprScale:= 1;
                if checkSum then
                    tmpsurf := LoadDataImageAltPath(Path, AltPath, FileName, imflags or ifDigestAlpha)
                else
                    tmpsurf := LoadDataImageHiDpi(Path, AltPath, FileName, imflags, (not saveSurf), sprScale);
                SpriteScale[ii]:= sprScale;
                end;

            if tmpsurf <> nil then
                begin
                if getImageDimensions then
                    begin
                    imageWidth:= tmpsurf^.w div sprScale;
                    imageHeight:= tmpsurf^.h div sprScale
                    end;
                if getDimensions then
                    if Height = -1 then //BlueWater
                        begin
                        Width:= tmpsurf^.w div sprScale;
                        Height:= (tmpsurf^.h div sprScale) div watFrames;
                        end
                    else if Height = -2 then //SDWater
                        begin
                        Width:= tmpsurf^.w div sprScale;
                        Height:= (tmpsurf^.h div sprScale) div watSDFrames;
                        end
                    else
                        begin
                        Width:= tmpsurf^.w div sprScale;
                        Height:= tmpsurf^.h div sprScale
                        end;
                if (ii in [sprAMAmmos, sprAMAmmosBW]) then
                    begin
                    // Optionally add ammos overlay from HWP file
                    tmpoverlay := LoadDataImage(Path, copy(FileName, 1, length(FileName)-5), (imflags and (not ifCritical)));
                    if tmpoverlay <> nil then
                        begin
                        copyToXY(tmpoverlay, tmpsurf, 0, 0);
                        SDL_FreeSurface(tmpoverlay)
                        end;

                    // Replace ExtraDamage icon with a variant showing "1,5" instead of "1.5"
                    // if the current locale uses a comma as a decimal separator.
                    if lDecimalSeparator = ',' then
                        begin
                        if ii = sprAMAmmos then
                            tmpoverlay:= LoadDataImage(ptAmmoMenu, 'Ammos_ExtraDamage_comma', ifNone)
                        else
                            tmpoverlay:= LoadDataImage(ptAmmoMenu, 'Ammos_bw_ExtraDamage_comma', ifNone);
                        if tmpoverlay <> nil then
                            begin
                            copyToXY(tmpoverlay, tmpsurf,
                               GetSurfaceFrameCoordinateX(tmpsurf, ord(amExtraDamage)-1, SpritesData[ii].Width, SpritesData[ii].Height),
                               GetSurfaceFrameCoordinateY(tmpsurf, ord(amExtraDamage)-1, SpritesData[ii].Height));
                            SDL_FreeSurface(tmpoverlay);
                            end;
                        end;
                    end;
                if (ii in [sprSky, sprSkyL, sprSkyR, sprHorizont, sprHorizontL, sprHorizontR]) then
                    begin
                    Texture:= Surface2TexScaled(tmpsurf, true, sprScale);
                    Texture^.Scale:= 2
                    end
                else if (ii in [sprWater, sprSDWater]) then
                    begin
                    Texture:= Surface2TexScaled(tmpsurf, false, sprScale);
                    // HACK: We should include some sprite attribute to define the texture wrap directions
                    if ((cReducedQuality and (rq2DWater or rqClampLess)) = 0) then
                        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
                    end
                else
                    begin
                    // Wind bars scroll across their texture width; clamp all other sprites
                    // to avoid bilinear wrap-around seams when upscaled (e.g. HiDPI or zoom).
                    Texture:= Surface2TexScaled(tmpsurf, not (ii in [sprWindL, sprWindR]), sprScale);
                    end;
                glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_PRIORITY, priority);
// This should maybe be flagged. It wastes quite a bit of memory.
                if not reload then
                    begin
{$IFDEF USE_CONTEXT_RESTORE}
                    Surface:= tmpsurf
{$ELSE}
                    if saveSurf then
                        Surface:= tmpsurf
                    else
                        SDL_FreeSurface(tmpsurf)
{$ENDIF}
                    end
                end
            else
                Surface:= nil
        end;

if (not cOnlyStats) and allOK then
    begin
    WriteNames(fnt16);

    if not reload then
        AddProgress;

    sprScale:= 1;
    tmpsurf:= LoadDataImageHiDpi(ptGraphics, ptNone, cHHFileName, ifAlpha or ifCritical or ifColorKey, true, sprScale);

    HHTexture:= Surface2TexScaled(tmpsurf, false, sprScale);
    SDL_FreeSurface(tmpsurf);

    InitHealth;

    FreeAndNilTexture(PauseTexture);
    PauseTexture:= RenderStringTex(trmsg[sidPaused], cCentralMessageColor, fntBig);
    FreeAndNilTexture(AFKTexture);
    AFKTexture:= RenderStringTex(trmsg[sidAFK], cCentralMessageColor, fntBig);
    keyConfirm:= KeyBindToName('confirm');
    keyQuit:= KeyBindToName('quit');
    FreeAndNilTexture(ConfirmTexture);
    ConfirmTexture:= RenderStringTex(FormatA(trmsg[sidConfirm], ansistring(keyConfirm), ansistring(keyQuit)), cCentralMessageColor, fntBig);
    FreeAndNilTexture(SyncTexture);
    SyncTexture:= RenderStringTex(trmsg[sidSync], cCentralMessageColor, fntBig);

    if not reload then
        AddProgress;

    // name of weapons in ammo menu
    for ai:= Low(TAmmoType) to High(TAmmoType) do
        with Ammoz[ai] do
            begin
            if checkFails(length(trAmmo[NameId]) > 0,'No default text/translation found for ammo type #' + intToStr(ord(ai)) + '!',true) then exit;
            tmpsurf:= TTF_RenderUTF8_Blended(Fontz[CheckCJKFont(trAmmo[NameId],fnt16)].Handle, PChar(trAmmo[NameId]), cWhiteColorChannels);
            if checkFails(tmpsurf <> nil,'Name-texture creation for ammo type #' + intToStr(ord(ai)) + ' failed!',true) then exit;
            tmpsurf:= doSurfaceConversion(tmpsurf);
            FreeAndNilTexture(NameTex);
            NameTex:= Surface2TexScaled(tmpsurf, false, cDpiScale);
            SDL_FreeSurface(tmpsurf)
            end;

    // number of weapons in ammo menu
    for i:= Low(CountTexz) to High(CountTexz) do
        begin
        tmpsurf:= TTF_RenderUTF8_Blended(Fontz[CheckCJKFont(trmsg[sidAmmoCount],fnt16)].Handle, Str2PChar(Format(shortstring(trmsg[sidAmmoCount]), IntToStr(i))), cWhiteColorChannels);
        if checkFails(tmpsurf <> nil,'Number texture creation for ammo type #' + intToStr(ord(ai)) + ' failed!',true) then exit;
        tmpsurf:= doSurfaceConversion(tmpsurf);
        FreeAndNilTexture(CountTexz[i]);
        CountTexz[i]:= Surface2TexScaled(tmpsurf, false, cDpiScale);
        SDL_FreeSurface(tmpsurf)
        end;

    if not reload then
        AddProgress;
    end;

IMG_Quit();
end;

procedure ReloadDpiResources();
var ai: TAmmoType;
    i: LongInt;
    tmpsurf: PSDL_Surface;
    keyConfirm, keyQuit: shortstring;
    ammoStr: ansistring;
begin
    if cOnlyStats or (not allOK) then
        exit;

    LoadFonts();
    ReloadCaptions(false);
    ReloadLines();
    WriteNames(fnt16);
    InitHealth();

    FreeAndNilTexture(PauseTexture);
    PauseTexture:= RenderStringTex(trmsg[sidPaused], cCentralMessageColor, fntBig);
    FreeAndNilTexture(AFKTexture);
    AFKTexture:= RenderStringTex(trmsg[sidAFK], cCentralMessageColor, fntBig);
    keyConfirm:= KeyBindToName('confirm');
    keyQuit:= KeyBindToName('quit');
    FreeAndNilTexture(ConfirmTexture);
    ConfirmTexture:= RenderStringTex(FormatA(trmsg[sidConfirm], ansistring(keyConfirm), ansistring(keyQuit)), cCentralMessageColor, fntBig);
    FreeAndNilTexture(SyncTexture);
    SyncTexture:= RenderStringTex(trmsg[sidSync], cCentralMessageColor, fntBig);

    for ai:= Low(TAmmoType) to High(TAmmoType) do
        with Ammoz[ai] do
            begin
            if length(trluaammo[NameId]) > 0 then
                ammoStr:= trluaammo[NameId]
            else
                ammoStr:= trAmmo[NameId];
            if length(ammoStr) > 0 then
                begin
                tmpsurf:= TTF_RenderUTF8_Blended(Fontz[CheckCJKFont(ammoStr, fnt16)].Handle, PChar(ammoStr), cWhiteColorChannels);
                if tmpsurf <> nil then
                    begin
                    tmpsurf:= doSurfaceConversion(tmpsurf);
                    FreeAndNilTexture(NameTex);
                    NameTex:= Surface2TexScaled(tmpsurf, false, cDpiScale);
                    SDL_FreeSurface(tmpsurf);
                    end;
                end;
            end;

    for i:= Low(CountTexz) to High(CountTexz) do
        begin
        tmpsurf:= TTF_RenderUTF8_Blended(Fontz[CheckCJKFont(trmsg[sidAmmoCount], fnt16)].Handle, Str2PChar(Format(shortstring(trmsg[sidAmmoCount]), IntToStr(i))), cWhiteColorChannels);
        if tmpsurf <> nil then
            begin
            tmpsurf:= doSurfaceConversion(tmpsurf);
            FreeAndNilTexture(CountTexz[i]);
            CountTexz[i]:= Surface2TexScaled(tmpsurf, false, cDpiScale);
            SDL_FreeSurface(tmpsurf);
            end;
        end;

    FreeAndNilTexture(WeaponTooltipTex);
    AmmoMenuInvalidated:= true;
end;

procedure StoreRelease(reload: boolean);
var ii: TSprite;
    ai: TAmmoType;
    i, t: LongInt;
begin
for ii:= Low(TSprite) to High(TSprite) do
    begin
    FreeAndNilTexture(SpritesData[ii].Texture);

    if (SpritesData[ii].Surface <> nil) and (not reload) then
        begin
        SDL_FreeSurface(SpritesData[ii].Surface);
        SpritesData[ii].Surface:= nil
        end
    end;
SDL_FreeSurface(MissionIcons);

// free the textures declared in uVariables
FreeAndNilTexture(ChefHatTexture);
FreeAndNilTexture(CrosshairTexture);
FreeAndNilTexture(WeaponTooltipTex);
FreeAndNilTexture(PauseTexture);
FreeAndNilTexture(AFKTexture);
FreeAndNilTexture(SyncTexture);
FreeAndNilTexture(ConfirmTexture);
FreeAndNilTexture(ropeIconTex);
FreeAndNilTexture(HHTexture);
FreeAndNilTexture(GenericHealthTexture);
// free all ammo name textures
for ai:= Low(TAmmoType) to High(TAmmoType) do
    FreeAndNilTexture(Ammoz[ai].NameTex);

// free all count textures
for i:= Low(CountTexz) to High(CountTexz) do
    begin
    FreeAndNilTexture(CountTexz[i]);
    CountTexz[i]:= nil
    end;

    for t:= 0 to Pred(ClansCount) do
        begin
        if ClansArray[t] <> nil then
            FreeAndNilTexture(ClansArray[t]^.HealthTex);
        end;

    // free all team and hedgehog textures
    for t:= 0 to Pred(TeamsCount) do
        begin
        if TeamsArray[t] <> nil then
            begin
            FreeAndNilTexture(TeamsArray[t]^.NameTagTex);
            FreeAndNilTexture(TeamsArray[t]^.GraveTex);
            FreeAndNilTexture(TeamsArray[t]^.AIKillsTex);
            FreeAndNilTexture(TeamsArray[t]^.FlagTex);

            for i:= 0 to cMaxHHIndex do
                begin
                FreeAndNilTexture(TeamsArray[t]^.Hedgehogs[i].NameTagTex);
                FreeAndNilTexture(TeamsArray[t]^.Hedgehogs[i].HealthTagTex);
                FreeAndNilTexture(TeamsArray[t]^.Hedgehogs[i].HatTex);
                end;
            end;
        end;

RendererCleanup();
end;


procedure RenderHealth(var Hedgehog: THedgehog);
var s: shortstring;
begin
FreeAndNilTexture(Hedgehog.HealthTagTex);
if Hedgehog.Gear <> nil then
    s:= IntToStr(Hedgehog.Gear^.Health)
else if Hedgehog.GearHidden <> nil then
    s:= IntToStr(Hedgehog.GearHidden^.Health)
else
    exit;
Hedgehog.HealthTagTex:= RenderStringTex(ansistring(s), Hedgehog.Team^.Clan^.Color, fnt16)
end;

function LoadImage(const filename: shortstring; imageFlags: LongInt): PSDL_Surface;
var tmpsurf: PSDL_Surface;
    s: shortstring;
    logMsg, digestMsg: shortstring;
    rwops: PSDL_RWops;
    y, x: LongInt;
    rowData: PByteArray;
begin
    LoadImage:= nil;
    digestMsg:= '';
    logMsg:= msgLoading + filename + '.png [flags: ' + inttostr(imageFlags) + ']';

    s:= filename + '.png';

    rwops:= nil;
    tmpsurf:= nil;

    if pfsExists(s) then
        begin
        // get data source
        rwops:= rwopsOpenRead(s);

        // load image with SDL (with freesrc param set to true)
        if rwops <> nil then
            tmpsurf:= IMG_Load_RW(rwops, true);
        end;

    // loading failed
    if tmpsurf = nil then
        begin
        // output sdl error if loading failed when data source was available
        if rwops <> nil then
            begin
            // anounce that loading failed
            OutError(logMsg + ' ' + msgFailed, false);

            if SDLCheck(false, 'LoadImage: ' + logMsg + ' ' + msgFailed, (imageFlags and ifCritical) <> 0) then
                exit;
            // rwops was already freed by IMG_Load_RW
            rwops:= nil;
            end
        else
            OutError(logMsg + ' ' + msgFailed, (imageFlags and ifCritical) <> 0);
        exit;
        end;

    if ((imageFlags and ifIgnoreCaps) = 0) and ((tmpsurf^.w > MaxTextureSize) or (tmpsurf^.h > MaxTextureSize)) then
        begin
        SDL_FreeSurface(tmpsurf);
        OutError(logMsg + ' ' + msgFailedSize, ((not cOnlyStats) and ((imageFlags and ifCritical) <> 0)));
        // dummy surface to replace non-critical textures that failed to load due to their size
        LoadImage:= SDL_CreateRGBSurface(SDL_SWSURFACE, 2, 2, 32, RMask, GMask, BMask, AMask);
        exit;
        end;

    tmpsurf:= doSurfaceConversion(tmpsurf);

    if (imageFlags and ifColorKey) <> 0 then
        if checkFails(SDL_SetColorKey(tmpsurf, SDL_TRUE, 0) = 0, errmsgTransparentSet, true) then exit;

    if ((imageFlags and (ifDigestAll or ifDigestAlpha)) <> 0)
        and (tmpsurf^.format^.BytesPerPixel = 4)then
        begin
        if SDL_MustLock(tmpsurf) then
            SDL_LockSurface(tmpsurf);

        if (imageFlags and ifDigestAll) <> 0 then
            begin
            for y := 0 to tmpsurf^.h - 1 do
                syncedPixelDigest:= Adler32Update(syncedPixelDigest, @PByteArray(tmpsurf^.pixels)^[y*tmpsurf^.pitch], tmpsurf^.w*4);
            digestMsg := ' [CD: ' + inttostr(syncedPixelDigest) + ']'
            end
        else if (imageFlags and ifDigestAlpha) <> 0 then
            begin
            rowData := GetMem(tmpsurf^.w);
            for y := 0 to tmpsurf^.h - 1 do
                begin
                for x := 0 to tmpsurf^.w - 1 do
                    rowData^[x] := PByteArray(tmpsurf^.pixels)^[y * tmpsurf^.pitch + x * 4 + AByteIndex];
                syncedPixelDigest:= Adler32Update(syncedPixelDigest, rowData, tmpsurf^.w);
                end;
            FreeMem(rowData, tmpsurf^.w);
            digestMsg := ' [AD: ' + inttostr(syncedPixelDigest) + ']'
            end;

        if SDL_MustLock(tmpsurf) then
            SDL_UnlockSurface(tmpsurf);
        end;

    // log success
    WriteLnToConsole(logMsg + ' ' + msgOK + ' (' + inttostr(tmpsurf^.w) + 'x' + inttostr(tmpsurf^.h) + ')' + digestMsg);

    LoadImage:= tmpsurf //Result
end;


function LoadDataImage(const path: TPathType; const filename: shortstring; imageFlags: LongInt): PSDL_Surface;
var tmpsurf: PSDL_Surface;
begin
    // check for file in user dir (never critical)
    tmpsurf:= LoadImage(cPathz[path] + '/' + filename, imageFlags);

    LoadDataImage:= tmpsurf;
end;


function LoadDataImageAltPath(const path, altPath: TPathType; const filename: shortstring; imageFlags: LongInt): PSDL_Surface;
var tmpsurf: PSDL_Surface;
begin
    // if there is no alternative path, just forward and return result
    if (altPath = ptNone) then
        exit(LoadDataImage(path, filename, imageFlags));

    // since we have a fallback path this search isn't critical yet
    tmpsurf:= LoadDataImage(path, filename, imageFlags and (not ifCritical));

    // if image still not found try alternative path
    if (tmpsurf = nil) then
        tmpsurf:= LoadDataImage(altPath, filename, imageFlags);

    LoadDataImageAltPath:= tmpsurf;
end;

function LoadDataImageHiDpi(const path, altPath: TPathType; const filename: shortstring; imageFlags: LongInt; allowHiDpi: boolean; var loadedScale: Byte): PSDL_Surface;
var tmpsurf: PSDL_Surface;
    nonCritFlags: LongInt;
begin
    loadedScale:= 1;
    if (not allowHiDpi) or (cDpiScale <= 1.0) then
        exit(LoadDataImageAltPath(path, altPath, filename, imageFlags));

    nonCritFlags:= imageFlags and (not ifCritical);

    // Check primary path first: prefer @2x, then 1x (so a theme's 1x override is not shadowed by altPath @2x)
    tmpsurf:= LoadDataImage(path, filename + '@2x', nonCritFlags);
    if tmpsurf <> nil then
        begin
        loadedScale:= 2;
        exit(tmpsurf);
        end;

    if altPath = ptNone then
        exit(LoadDataImage(path, filename, imageFlags));

    tmpsurf:= LoadDataImage(path, filename, nonCritFlags);
    if tmpsurf <> nil then
        exit(tmpsurf);

    // Fallback to altPath: prefer @2x, then 1x
    tmpsurf:= LoadDataImage(altPath, filename + '@2x', nonCritFlags);
    if tmpsurf <> nil then
        begin
        loadedScale:= 2;
        exit(tmpsurf);
        end;

    LoadDataImageHiDpi:= LoadDataImage(altPath, filename, imageFlags);
end;

function LoadDataImageAltFile(const path: TPathType; const filename, altFile: shortstring; imageFlags: LongInt): PSDL_Surface;
var tmpsurf: PSDL_Surface;
begin
    // if there is no alternative filename, just forward and return result
    if (altFile = '') then
        exit(LoadDataImage(path, filename, imageFlags));

    // since we have a fallback filename this search isn't critical yet
    tmpsurf:= LoadDataImage(path, filename, imageFlags and (not ifCritical));

    // if image still not found try alternative filename
    if (tmpsurf = nil) then
        tmpsurf:= LoadDataImage(path, altFile, imageFlags);

    LoadDataImageAltFile:= tmpsurf;
end;

procedure LoadHedgehogHat(var HH: THedgehog; newHat: shortstring);
begin
    LoadHedgehogHat2(HH, newHat, false);
end;

procedure LoadHedgehogHat2(var HH: THedgehog; newHat: shortstring; allowSurfReuse: boolean);
begin
    // free the mem of any previously assigned texture.  This was previously only if the new one could be loaded, but, NoHat is usually a better choice
    if HH.HatTex <> nil then
        FreeAndNilTexture(HH.HatTex);

    // load new hat surface if this hat is different than the one already loaded
    if newHat <> prevHat then
        begin
        freeTmpHatSurf();
        tmpHatSurf:= LoadDataImage(ptHats, newHat, ifNone);
        end;

AddFileLog('Hat => '+newHat);
    // only do something if the hat could be loaded
    if tmpHatSurf <> nil then
        begin
AddFileLog('Got Hat');

        // assign new hat to hedgehog
        HH.HatTex:= Surface2Tex(tmpHatSurf, true);

        // remember that this hat was used last
        if allowSurfReuse then
            prevHat:= newHat
        // cleanup: free temporary surface mem
        else
            freeTmpHatSurf();
        end;
end;

// Load default clan colors from config fiile
procedure LoadDefaultClanColors(s: shortstring);
var i: LongInt;
    f: PFSFile;
    key, value, l, temp: shortstring;
    color, tempColor: Longword;
    clanID, tempClanID: byte;
begin
    if cOnlyStats then exit;

    WriteLnToConsole('Loading default clan colors from: ' + s);

    l:= '';
    if pfsExists(s) then
        begin
        f:= pfsOpenRead(s);
        while (not pfsEOF(f)) and (l <> '[colors]') do
            pfsReadLn(f, l);

        while (not pfsEOF(f)) and (l <> '') do
            begin
            pfsReadLn(f, l);

            key:= '';
            i:= 1;
            while (i <= length(l)) and (l[i] <> '=') do
                begin
                key:= key + l[i];
                inc(i)
                end;
            temp:= copy(key, 1, 5);
            if temp = 'color' then
                begin
                temp:= copy(key, 6, length(key) - 5);
                tempClanID:= StrToInt(temp);
                clanID:= tempClanID
                end
            else
                continue;

            if i < length(l) then
                begin
                value:= copy(l, i + 1, length(l) - i);
                if (length(value) = 2) and (value[1] = '\') then
                    value:= value[1] + ''
                else if (value[1] = '"') and (value[length(value)] = '"') then
                    value:= copy(value, 2, length(value) - 2);
                if value[1] <> '#' then
                    continue;
                temp:= copy(value, 2, length(value) - 1);
                tempColor:= StrToInt('$'+temp);
                color:= tempColor
                end;

            if clanID <= cClanColors then
                ClanColorArray[clanID]:= color;

            end;

        pfsClose(f)
        end
        else
            WriteLnToConsole('Settings file not found');
end;


procedure SetupOpenGLAttributes;
begin
{$IFDEF IPHONEOS}
    SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 0);
    SDL_GL_SetAttribute(SDL_GL_RETAINED_BACKING, 1);
 
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 1);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 1);
{$ELSE}
    SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
{$ENDIF}
    SDL_GL_SetAttribute(SDL_GL_RED_SIZE, 5);
    SDL_GL_SetAttribute(SDL_GL_GREEN_SIZE, 6);
    SDL_GL_SetAttribute(SDL_GL_BLUE_SIZE, 5);
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 0);         // no depth buffer
    SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 0);         // no alpha channel
    SDL_GL_SetAttribute(SDL_GL_BUFFER_SIZE, 16);       // buffer should be 16
{$IFNDEF DARWIN}
    SDL_GL_SetAttribute(SDL_GL_ACCELERATED_VISUAL, 1); // force hw rendering except on macOS
{$ENDIF}
end;

procedure UpdateScreenSizeFromWindow;
var winW, winH, drawW, drawH, displayIdx: LongInt;
    backingScale, newScale, prevScale: GLfloat;
    ddpi, hdpi, vdpi: Single;
begin
    if (SDLwindow = nil) or (GameType = gmtRecord) then
        begin
        cDrawableWidth:= cScreenWidth;
        cDrawableHeight:= cScreenHeight;
        cWindowWidth:= cScreenWidth;
        cWindowHeight:= cScreenHeight;
        cDpiScale:= 1.0;
        cMouseScale:= 1.0;
        exit;
        end;

    winW:= 0; winH:= 0;
    drawW:= 0; drawH:= 0;
    SDL_GetWindowSize(SDLwindow, @winW, @winH);
    SDL_GL_GetDrawableSize(SDLwindow, @drawW, @drawH);

    if (winW <= 0) or (winH <= 0) then
        begin
        winW:= cWindowWidth;
        winH:= cWindowHeight;
        end;
    if (drawW <= 0) or (drawH <= 0) then
        begin
        drawW:= winW;
        drawH:= winH;
        end;

    cWindowWidth:= winW;
    cWindowHeight:= winH;
    cDrawableWidth:= drawW;
    cDrawableHeight:= drawH;

    if winW > 0 then
        backingScale:= drawW / winW
    else
        backingScale:= 1.0;

    prevScale:= cDpiScale;

    if cUserDpiScale > 0.0 then
        newScale:= cUserDpiScale
    else if backingScale > 1.05 then
        newScale:= backingScale
    else
        begin
        newScale:= 1.0;
        {$IFNDEF DARWIN}
        displayIdx:= SDL_GetWindowDisplayIndex(SDLwindow);
        ddpi:= 0.0; hdpi:= 0.0; vdpi:= 0.0;
        if (displayIdx >= 0) and (SDL_GetDisplayDPI(displayIdx, @ddpi, @hdpi, @vdpi) = 0) and (ddpi >= 132.0) then
            begin
            // Snap to 0.25 increments (1.5, 1.75, 2.0, ...) to avoid awkward fractional scales
            newScale:= round(ddpi / 24.0) * 0.25;
            if newScale > 4.0 then
                newScale:= 4.0;
            end;
        {$ENDIF}
        end;

    // Prevent logical screen from shrinking below minimum supported dimensions
    if (newScale > 1.0) and (cDrawableWidth / newScale < cMinScreenWidth) then
        newScale:= cDrawableWidth / cMinScreenWidth;
    if (newScale > 1.0) and (cDrawableHeight / newScale < cMinScreenHeight) then
        newScale:= cDrawableHeight / cMinScreenHeight;
    if newScale < 0.5 then
        newScale:= 0.5;

    cDpiScale:= newScale;
    cScreenWidth:= max(2 * (round(cDrawableWidth / cDpiScale) div 2), 2);
    cScreenHeight:= max(2 * (round(cDrawableHeight / cDpiScale) div 2), 2);

    if cWindowWidth > 0 then
        cMouseScale:= cScreenWidth / cWindowWidth
    else
        cMouseScale:= 1.0;

    if abs(cDpiScale - prevScale) > 0.01 then
        cDpiScaleChanged:= true;

    AddFileLog('Screen size: window=' + IntToStr(cWindowWidth) + 'x' + IntToStr(cWindowHeight) +
               ', drawable=' + IntToStr(cDrawableWidth) + 'x' + IntToStr(cDrawableHeight) +
               ', logical=' + IntToStr(cScreenWidth) + 'x' + IntToStr(cScreenHeight) +
               ', dpiScale=' + IntToStr(round(cDpiScale * 100)) + '%');
end;

procedure SetupOpenGL;
begin
    AddFileLog('Setting up OpenGL (using driver: ' + shortstring(SDL_GetCurrentVideoDriver()) + ')');

    // TODO: this function creates an opengles1.1 context
    // un-comment below and add proper logic to support opengles2.0
    //SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 2);
    //SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
    if SDLGLcontext = nil then
        SDLGLcontext:= SDL_GL_CreateContext(SDLwindow);
    if SDLCheck(SDLGLcontext <> nil, 'SDLGLcontext', true) then exit;
    SDL_GL_SetSwapInterval(1);

    UpdateScreenSizeFromWindow();
    RendererSetup();

// gl2 init/matrix code was here, but removed
end;

////////////////////////////////////////////////////////////////////////////////
procedure AddProgress;
var r: TSDL_Rect;
    texsurf: PSDL_Surface;
    sprScale: Byte;
begin
    if cOnlyStats then exit;
    if Step = 0 then
    begin
        WriteToConsole(msgLoading + 'progress sprite: ');
        sprScale:= 1;
        texsurf:= LoadDataImageHiDpi(ptGraphics, ptNone, 'Progress', ifCritical or ifColorKey, true, sprScale);

        ProgrTex:= Surface2TexScaled(texsurf, false, sprScale);

        LoadingText:= RenderStringTex(trmsg[sidLoading], $FFF39EE8, fntBig);

        squaresize:= (texsurf^.w div sprScale) shr 1;
        numsquares:= (texsurf^.h div sprScale) div squaresize;
        SDL_FreeSurface(texsurf);

        {$IFNDEF PAS2C}
        with mobileRecord do
            if GameLoading <> nil then
                GameLoading();
        {$ENDIF}
        end;

    if checkFails((ProgrTex <> nil) and (LoadingText <> nil), 'Error - Progress or Loading texture is nil!', true) then exit;

    if not cWindowHidden then
        begin
        RenderClear();
        if Step < numsquares then
            r.x:= 0
        else
            r.x:= squaresize;

        r.y:= (Step mod numsquares) * squaresize;
        r.w:= squaresize;
        r.h:= squaresize;

        DrawTextureFromRect( -squaresize div 2, (cScreenHeight - squaresize) shr 1, @r, ProgrTex);
        DrawTexture( -LoadingText^.w div 2, (cScreenHeight - LoadingText^.h) shr 1 - (squaresize div 2) - (LoadingText^.h div 2) - 8, LoadingText);

        SwapBuffers;
        end;

    inc(Step);
end;

procedure FinishProgress;
begin
    {$IFNDEF PAS2C}
    with mobileRecord do
        if GameLoaded <> nil then
            GameLoaded();
    {$ENDIF}
    WriteLnToConsole('Freeing progress textures... ');
    FreeAndNilTexture(ProgrTex);
    FreeAndNilTexture(LoadingText);
    Step:= 0
end;

function RenderHelpWindow(caption, subcaption, description, extra: ansistring; extracolor: LongInt; iconsurf: PSDL_Surface; iconrect: PSDL_Rect): PTexture;
var tmpsurf: PSDL_SURFACE;
    w, h, i, j: LongInt;
    font: THWFont;
    r, r2: TSDL_Rect;
    wa, ha, border, pad2, iconSize, iconSpace, extraH: LongInt;
    tmpline, tmpline2, tmpline3, tmpdesc: ansistring;
begin
// make sure there is a caption as well as a sub caption - description is optional
if length(caption) = 0 then
    caption:= ansistring('???');
if length(subcaption) = 0 then
    subcaption:= ansistring(_S' ');

font:= CheckCJKFont(caption,fnt16);
font:= CheckCJKFont(subcaption,font);
font:= CheckCJKFont(description,font);
font:= CheckCJKFont(extra,font);

w:= 0;
h:= 0;
border:= max(2, round(cFontBorder * cDpiScale));
pad2:= max(1, round(2 * cDpiScale));
iconSize:= max(1, round(32 * cDpiScale));
iconSpace:= max(1, round(36 * cDpiScale));
extraH:= max(1, round(8 * cDpiScale));
wa:= border * 2 + pad2 * 2;
ha:= border * 2;

i:= 0; j:= 0; // avoid compiler hints

// TODO: Recheck height/position calculation

// get caption's dimensions
TTF_SizeUTF8(Fontz[font].Handle, PChar(caption), @i, @j);
// width adds iconSpace (image + space)
w:= i + iconSpace + wa;
h:= j + ha;

// get sub caption's dimensions
TTF_SizeUTF8(Fontz[font].Handle, PChar(subcaption), @i, @j);
// width adds iconSpace (image + space)
if w < (i + iconSpace + wa) then
    w:= i + iconSpace + wa;
inc(h, j + ha);

// get description's dimensions
tmpdesc:= description;
while length(tmpdesc) > 0 do
    begin
    tmpline:= tmpdesc;
    EscapeCharA(tmpline, '|');
    SplitByCharA(tmpline, tmpdesc, '|');
    UnEscapeCharA(tmpline, '|');
    if length(tmpline) > 0 then
        begin
        TTF_SizeUTF8(Fontz[font].Handle, PChar(tmpline), @i, @j);
        if w < (i + wa) then
            w:= i + wa;
        inc(h, j + ha)
        end
    end;

if length(extra) > 0 then
    begin
    // get extra label's dimensions
    TTF_SizeUTF8(Fontz[font].Handle, PChar(extra), @i, @j);
    if w < (i + wa) then
        w:= i + wa;
    inc(h, j + ha);
    end;

// add borders space
inc(w, wa);
inc(h, ha + extraH);

tmpsurf:= SDL_CreateRGBSurface(SDL_SWSURFACE, w, h, 32, RMask, GMask, BMask, AMask);
if checkFails(tmpsurf <> nil, 'RenderHelpWindow: fail to create surface', true) then exit(nil);

// render border and background
r.x:= 0;
r.y:= 0;
r.w:= w;
r.h:= h;
DrawRoundRectScaled(@r, cWhiteColor, cNearBlackColor, tmpsurf, true, border);

// render caption
r:= WriteInRect(tmpsurf, iconSpace + border + pad2, ha, $ffffffff, font, PChar(caption));
// render sub caption
r:= WriteInRect(tmpsurf, iconSpace + border + pad2, r.y + r.h, $ffc7c7c7, font, PChar(subcaption));

// render all description lines
tmpdesc:= description;
while length(tmpdesc) > 0 do
    begin
    tmpline:= tmpdesc;
    EscapeCharA(tmpline, '|');
    SplitByCharA(tmpline, tmpdesc, '|');
    UnEscapeCharA(tmpline, '|');
    r2:= r;
    if length(tmpline) > 0 then
        begin

        // Render highlighted caption if there is a ':',
        // from the beginning of the line to (and including) the ':'.
        // With '::', the colons will be suppressed in the final text.
        EscapeCharA(tmpline, ':');
        tmpline2:= _S'';
        SplitByCharA(tmpline, tmpline2, ':');
        if length(tmpline2) > 0 then
            begin
            if (tmpline2[1] <> ':') then
                begin
                tmpline:= tmpline + ':';
                tmpline3:= tmpline + tmpline2;
                end
            else
                tmpline3:= tmpline + Copy(tmpline2, 2, Length(tmpline2)-1);
            UnEscapeCharA(tmpline3, ':');
            r:= WriteInRect(tmpsurf, border + pad2, r.y + r.h, $ff707070, font, PChar(tmpline3));
            WriteInRect(tmpsurf, border + pad2, r2.y + r2.h, $ffc7c7c7, font, PChar(tmpline));
            end
        else
            begin
            UnEscapeCharA(tmpline, ':');
            r:= WriteInRect(tmpsurf, border + pad2, r.y + r.h, $ff707070, font, PChar(tmpline));
            end
        end;
    end;

if length(extra) > 0 then
    r:= WriteInRect(tmpsurf, border + pad2, r.y + r.h, extracolor, font, PChar(extra));

r.x:= border + round(6 * cDpiScale);
r.y:= border + round(4 * cDpiScale);
r.w:= iconSize;
r.h:= iconSize;
SDL_FillRect(tmpsurf, @r, SDL_MapRGB(tmpsurf^.format, 0, 0, 0));
if iconSize = 32 then
    SDL_UpperBlit(iconsurf, iconrect, tmpsurf, @r)
else
    SDL_UpperBlitScaled(iconsurf, iconrect, tmpsurf, @r);

RenderHelpWindow:= Surface2TexScaled(tmpsurf, true, cDpiScale);
SDL_FreeSurface(tmpsurf)
end;

procedure RenderWeaponTooltip(atype: TAmmoType);
var r: TSDL_Rect;
    i: LongInt;
    ammoname: ansistring;
    ammocap: ansistring;
    ammodesc: ansistring;
    extra: ansistring;
    extracolor: LongInt;
begin
// don't do anything if the window shouldn't be shown
    if (cReducedQuality and rqTooltipsOff) <> 0 then
        begin
        WeaponTooltipTex:= nil;
        exit
        end;

// free old texture
FreeAndNilTexture(WeaponTooltipTex);

// image region
i:= LongInt(atype) - 1;
r.x:= (i shr 4) * 32;
r.y:= (i mod 16) * 32;
r.w:= 32;
r.h:= 32;

// default (no extra text)
extra:= _S'';
extracolor:= 0;

if (trluaammoe[Ammoz[atype].NameId] = true) then
    if (CurrentTeam <> nil) and (Ammoz[atype].SkipTurns >= CurrentTeam^.Clan^.TurnNumber) then // weapon or utility is not yet available
        begin
        if (atype = amTardis) and (SuddenDeathActive) then
            extra:= trmsg[sidNotAvailableInSD]
        else
            extra:= trmsg[sidNotYetAvailable];
        extracolor:= LongInt($ffc77070);
        end
    else if ((((GameFlags and gfInfAttack) <> 0) and ((Ammoz[atype].Ammo.Propz and ammoprop_ForceTurnEnd) = 0)) or ((Ammoz[atype].Ammo.Propz and ammoprop_NoRoundEnd) <> 0)) and (not (PlacingHogs and (atype = amTeleport))) then
        // weapon or utility will not end your turn
        begin
        extra:= trmsg[sidNoEndTurn];
        extracolor:= LongInt($ff70c770);
        end;

if length(trluaammo[Ammoz[atype].NameId]) > 0  then
    ammoname := trluaammo[Ammoz[atype].NameId]
else
    ammoname := trammo[Ammoz[atype].NameId];

if length(trluaammoc[Ammoz[atype].NameId]) > 0 then
    ammocap := trluaammoc[Ammoz[atype].NameId]
else
    ammocap := trammoc[Ammoz[atype].NameId];

if length(trluaammod[Ammoz[atype].NameId]) > 0 then
    ammodesc := trluaammod[Ammoz[atype].NameId]
else
    ammodesc := trammod[Ammoz[atype].NameId];

if length(trluaammoa[Ammoz[atype].NameId]) > 0 then
    ammodesc := ammodesc + '|' + trluaammoa[Ammoz[atype].NameId];

// render window and return the texture
WeaponTooltipTex:= RenderHelpWindow(ammoname, ammocap, ammodesc, extra, extracolor, SpritesData[sprAMAmmos].Surface, @r)
end;

procedure ShowWeaponTooltip(x, y: LongInt);
begin
// draw the texture if it exists
if WeaponTooltipTex <> nil then
    DrawTexture(x, y, WeaponTooltipTex)
end;

{$IFDEF USE_VIDEO_RECORDING}
procedure InitOffscreenOpenGL;
begin
{$IFDEF APPLE}{$IFNDEF PAS2C}
    SetExceptionMask(GetExceptionMask + [exInvalidOp, exOverflow]);
{$ENDIF}{$ENDIF}
    // create hidden window
    SDLwindow:= SDL_CreateWindow(PChar('hedgewars video rendering (SDL2 hidden window)'),
                                 SDL_WINDOWPOS_CENTERED_MASK, SDL_WINDOWPOS_CENTERED_MASK,
                                 cScreenWidth, cScreenHeight,
                                 SDL_WINDOW_HIDDEN or SDL_WINDOW_OPENGL);
    if SDLCheck(SDLwindow <> nil, 'SDL_CreateWindow', true) then exit;
    SetupOpenGL();
end;
{$ENDIF} // USE_VIDEO_RECORDING

procedure chFullScr(var s: shortstring);
var flags: Longword = 0;
    reinit: boolean = false;
    {$IFNDEF DARWIN}ico: PSDL_Surface;{$ENDIF}
    x, y, winW, winH: LongInt;
begin
    if cOnlyStats then
        begin
        MaxTextureSize:= 1024;
        exit
        end;
    if Length(s) = 0 then
         cFullScreen:= (not cFullScreen)
    else cFullScreen:= s = '1';

    if cFullScreen then
        begin
        winW:= cFullscreenWidth;
        winH:= cFullscreenHeight;
        end
    else
        begin
        winW:= cWindowedWidth;
        winH:= cWindowedHeight;
        end;
    cWindowWidth:= winW;
    cWindowHeight:= winH;

    AddFileLog('Preparing to change video parameters...');
    if SDLwindow = nil then
        begin
        // set window title
        WriteToConsole('Init SDL_image... ');
        if SDLCheck(IMG_Init(IMG_INIT_PNG) <> 0, 'IMG_Init', true) then exit;
        WriteLnToConsole(msgOK);
        end
    else
        begin
        AmmoMenuInvalidated:= true;
{$IFDEF IPHONEOS}
        UpdateScreenSizeFromWindow();
        // chFullScr is called when there is a rotation event and needs the SetScale and SetupOpenGL to set up the new resolution
        // this 6 gl functions are the relevant ones and are hacked together here for optimisation
        glMatrixMode(GL_MODELVIEW);
        glPopMatrix;
        glLoadIdentity();
        glScalef(2.0 / cScreenWidth, -2.0 / cScreenHeight, 1.0);
        glTranslatef(0, -cScreenHeight / 2, 0);
        glViewport(0, 0, cDrawableWidth, cDrawableHeight);
        exit;
{$ELSE}
        SetScale(cDefaultZoomLevel);
    {$IFDEF USE_CONTEXT_RESTORE}
        reinit:= true;
        StoreRelease(true);
        ResetLand;
        ResetWorldTex;
        //uTextures.freeModule; //DEBUG ONLY
    {$ENDIF}
        AddFileLog('Freeing old primary surface...');
{$ENDIF}
        end;

    // these attributes must be set up before creating the sdl window
{$IFNDEF WINDOWS}
(* On a large number of testers machines, SDL default to software rendering
   when opengl attributes were set. These attributes were "set" after
   CreateWindow in .15, which probably did nothing.
   IMO we should rely on the gl_config defaults from SDL, and use
   SDL_GL_GetAttribute to possibly post warnings if any bad values are set.
 *)
    SetupOpenGLAttributes();
{$ENDIF}

    // these values in x and y make the window appear in the center
    x:= SDL_WINDOWPOS_CENTERED_MASK;
    y:= SDL_WINDOWPOS_CENTERED_MASK;

{$IFDEF APPLE}{$IFNDEF PAS2C}
    SetExceptionMask(GetExceptionMask + [exInvalidOp, exOverflow]);
{$ENDIF}{$ENDIF}
    if SDLwindow = nil then
        begin

        // SDL_WINDOW_RESIZABLE makes the window resizable and
        //  respond to rotation events on mobile devices
        flags:= SDL_WINDOW_OPENGL or SDL_WINDOW_SHOWN or SDL_WINDOW_RESIZABLE or SDL_WINDOW_ALLOW_HIGHDPI;

        {$IFDEF MOBILE}
        if isPhone() then
            SDL_SetHint('SDL_IOS_ORIENTATIONS','LandscapeLeft LandscapeRight');
        // no need for borders on mobile devices
        flags:= flags or SDL_WINDOW_BORDERLESS;
        {$ENDIF}

        if cFullScreen then
            flags:= flags or SDL_WINDOW_FULLSCREEN;

        SDLwindow:= SDL_CreateWindow(PChar('Hedgewars'), x, y, winW, winH, flags);
        end
    // we're toggling
    else if Length(s) = 0 then
        begin
        if cFullScreen then
            begin
            SDL_SetWindowSize(SDLwindow, winW, winH);
            SDL_SetWindowFullscreen(SDLwindow, SDL_WINDOW_FULLSCREEN);
            end
        else
            begin
            SDL_SetWindowFullscreen(SDLwindow, 0);
            SDL_SetWindowSize(SDLwindow, winW, winH);
            SDL_SetWindowPosition(SDLwindow, x, y);
            end;
        end;

    if SDLCheck(SDLwindow <> nil, 'SDL_CreateWindow', true) then exit;

    // load engine ico
    {$IFNDEF DARWIN}
    ico:= LoadDataImage(ptGraphics, 'hwengine', ifIgnoreCaps);
    if ico <> nil then
        begin
        SDL_SetWindowIcon(SDLwindow, ico);
        SDL_FreeSurface(ico);
        end;
    {$ENDIF}
    SetupOpenGL();
    updateViewLimits();

    if reinit then
        begin
        // clean the window from any previous content
        RenderClear();
        if SuddenDeathDmg then
            SetSkyColor(SDSkyColor.r * (SDTint.r/255) / 255, SDSkyColor.g * (SDTint.g/255) / 255, SDSkyColor.b * (SDTint.b/255) / 255)
        else if ((cReducedQuality and rqNoBackground) = 0) then
            SetSkyColor(SkyColor.r / 255, SkyColor.g / 255, SkyColor.b / 255)
        else
            SetSkyColor(RQSkyColor.r / 255, RQSkyColor.g / 255, RQSkyColor.b / 255);

        // reload everything we had before
        ReloadCaptions(false);
        ReloadLines;
        StoreLoad(true);
        // redraw all land
        UpdateLandTexture(0, LAND_WIDTH, 0, LAND_HEIGHT, false);
        end;
end;

// for sdl1.2 we directly call SDL_WarpMouse()
// for sdl2 we provide a SDL_WarpMouse() which just calls this function
// this has the advantage of reducing 'uses' and 'ifdef' statements
// (SDLwindow is a private member of this module)
procedure WarpMouse(x, y: Word); 
begin
    SDL_WarpMouseInWindow(SDLwindow, x, y);
end;

procedure SwapBuffers; {$IFDEF USE_VIDEO_RECORDING}cdecl{$ELSE}inline{$ENDIF};
begin
    if (GameType = gmtRecord) or cWindowHidden then
        exit;
    SDL_GL_SwapWindow(SDLwindow);
end;

procedure SetSkyColor(r, g, b: real);
begin
    RenderSetClearColor(r, g, b, 0.99)
end;

procedure initModule;
var ai: TAmmoType;
    ii: TSprite;
    i: LongInt;
begin
    RegisterVariable('fullscr', @chFullScr, true);

    for ii:= Low(TSprite) to High(TSprite) do
        SpriteScale[ii]:= 1;

    cScaleFactor:= 2.0;
    updateViewLimits();
    Step:= 0;
    ProgrTex:= nil;
    SupportNPOTT:= false;

    // init all ammo name texture pointers
    for ai:= Low(TAmmoType) to High(TAmmoType) do
    begin
        Ammoz[ai].NameTex := nil;
    end;
    // init all count texture pointers
    for i:= Low(CountTexz) to High(CountTexz) do
        CountTexz[i] := nil;
    SDLwindow:= nil;
    SDLGLcontext:= nil;

    prevHat:= 'NoHat';
    tmpHatSurf:= nil;
end;

procedure freeModule;
var fi: THWFont;
begin
    StoreRelease(false);
    // make sure fonts are cleaned up
    for fi:= Low(THWFont) to High(THWFont) do
        with Fontz[fi] do
            begin
            if Handle <> nil then
                begin
                TTF_CloseFont(Handle);
                Handle:= nil;
                end;
            end;

    TTF_Quit();
    SDL_GL_DeleteContext(SDLGLcontext);
    SDL_DestroyWindow(SDLwindow);
    SDL_Quit();
end;
end.
