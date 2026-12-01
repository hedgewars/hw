{$INCLUDE "options.inc"}

unit uCursor;

interface

procedure init;
procedure resetPosition;
procedure resetPositionDelta();
procedure updatePositionDelta(xrel, yrel: LongInt);
procedure updatePosition();
procedure handlePositionUpdate(x, y: LongInt);

implementation

uses SDLh, uVariables, uTypes;

var CursorDeltaFracX, CursorDeltaFracY: real;

procedure init;
begin
    CursorDeltaFracX:= 0.0;
    CursorDeltaFracY:= 0.0;
    SDL_ShowCursor(SDL_DISABLE);
    resetPosition();
{$IFNDEF USE_TOUCH_INTERFACE}
    SDL_SetRelativeMouseMode(SDL_TRUE);
{$ENDIF}
end;

procedure resetPosition;
begin
    if GameType = gmtRecord then
        exit;
    SDL_WarpMouse(cWindowWidth div 2, cWindowHeight div 2);
    resetPositionDelta();
end;

procedure resetPositionDelta();
begin
    CursorPointDelta.X:= 0;
    CursorPointDelta.Y:= 0;
end;

procedure updatePositionDelta(xrel, yrel: LongInt);
var dx, dy: LongInt;
begin
    if cMouseScale = 1.0 then
        begin
        CursorPointDelta.X:= CursorPointDelta.X + xrel;
        CursorPointDelta.Y:= CursorPointDelta.Y + yrel;
        end
    else
        begin
        CursorDeltaFracX:= CursorDeltaFracX + xrel * cMouseScale;
        CursorDeltaFracY:= CursorDeltaFracY + yrel * cMouseScale;
        dx:= trunc(CursorDeltaFracX);
        dy:= trunc(CursorDeltaFracY);
        CursorDeltaFracX:= CursorDeltaFracX - dx;
        CursorDeltaFracY:= CursorDeltaFracY - dy;
        CursorPointDelta.X:= CursorPointDelta.X + dx;
        CursorPointDelta.Y:= CursorPointDelta.Y + dy;
        end;
end;

procedure updatePosition();
begin
    handlePositionUpdate(CursorPointDelta.X, CursorPointDelta.Y);
    resetPositionDelta();
end;

procedure handlePositionUpdate(x, y: LongInt);
begin
    CursorPoint.X:= CursorPoint.X + x;
    CursorPoint.Y:= CursorPoint.Y - y;
end;

end.
