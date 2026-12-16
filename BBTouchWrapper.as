package
{
    import flash.display.Bitmap;
    import flash.display.BitmapData;
    import flash.display.Loader;
    import flash.display.Sprite;
    import flash.display.StageScaleMode;
    import flash.events.Event;
    import flash.events.KeyboardEvent;
    import flash.events.MouseEvent;
    import flash.events.TouchEvent;
    import flash.events.UncaughtErrorEvent;
    import flash.geom.Matrix;
    import flash.geom.Point;
    import flash.geom.Rectangle;
    import flash.net.URLRequest;
    import flash.system.ApplicationDomain;
    import flash.text.TextField;
    import flash.text.TextFormat;
    import flash.ui.Multitouch;
    import flash.ui.MultitouchInputMode;
    import flash.utils.getQualifiedClassName;
    import flash.utils.getTimer;

    // Loads battle-bowlers.swf and adds touch controls on top of it.
    //   left half of the screen  : floating joystick -> W A S D
    //   right half of the screen : floating aim stick, release = throw
    //   bottom strip             : stomp (Space)
    //   top icons                : switch character (1 2 3)
    // Controls are visible only while a level is really being played.
    public class BBTouchWrapper extends Sprite
    {
        private static const SHOW_STICKS:Boolean = false;  // true = draw the joystick / aim ball under the finger again
        private static const AIM_LIKE_MOUSE:Boolean = false; // true = aim arrow points AT the finger, false = in the direction the finger moved
        private static const TOP_SAFE:Number = 56; // touches this close to the top belong to the game (pause button)

        private var loader:Loader;
        private var backLayer:Sprite;
        private var layer:Sprite;
        private var buttons:Vector.<TouchBtn>;
        private var iconBtns:Vector.<TouchBtn>;
        private var moveStick:FloatStick;
        private var aimStick:FloatStick;
        private var lastSX:Number = 0;
        private var lastSY:Number = 0;
        private var fireDelay:int = 0;
        private var keyHeld:Object = {};
        private var menuInst:Object = null;
        private var gameUp:Boolean = false;
        private var firing:Boolean = false;
        private var popCls:Class = null;
        private var errField:TextField;
        private var errLog:Object = {};
        private var errTime:int = 0;
        private var lastDiag:String = "";
        private var marginX:Number = 0; // extra visible width on each side, in game units
        private var marginY:Number = 0;
        private var lastState:String = "";
        private var fillT1:int = 0;
        private var fillT2:int = 0;

        public function BBTouchWrapper()
        {
            if (stage)
            {
                init();
            }
            else
            {
                addEventListener(Event.ADDED_TO_STAGE, init);
            }
        }

        private function init(e:Event = null):void
        {
            removeEventListener(Event.ADDED_TO_STAGE, init);
            stage.scaleMode = StageScaleMode.SHOW_ALL;
            stage.align = "";
            computeMargins();

            try
            {
                if (Multitouch.supportsTouchEvents)
                {
                    Multitouch.inputMode = MultitouchInputMode.TOUCH_POINT;
                }
            }
            catch (err:Error)
            {
            }

            loader = new Loader();
            addChild(loader);
            backLayer = new Sprite();
            addChildAt(backLayer, 0); // extended background goes behind the game
            loader.contentLoaderInfo.uncaughtErrorEvents.addEventListener(UncaughtErrorEvent.UNCAUGHT_ERROR, onUncaught);
            loader.load(new URLRequest("app:/battle-bowlers.swf"));

            buildOverlay();
            buildErrorField();

            stage.addEventListener(TouchEvent.TOUCH_BEGIN, onTouchBeginCapture, true);
            stage.addEventListener(MouseEvent.MOUSE_DOWN, onMouseDownCapture, true);
            stage.addEventListener(MouseEvent.MOUSE_MOVE, onMouseMoveCapture, true);
            stage.addEventListener(MouseEvent.MOUSE_UP, onMouseUp);
            stage.addEventListener(TouchEvent.TOUCH_MOVE, onTouchMove);
            stage.addEventListener(TouchEvent.TOUCH_END, onTouchEnd);
            stage.addEventListener(Event.DEACTIVATE, releaseAll);
            addEventListener(Event.ENTER_FRAME, onFrame);
        }

        private function buildOverlay():void
        {
            buttons = new Vector.<TouchBtn>();
            layer = new Sprite();
            layer.visible = false; // shown only during gameplay
            addChild(layer);

            var L:Number = -marginX;           // left edge of the visible area
            var R:Number = 600 + marginX;      // right edge
            var T:Number = -marginY;           // top edge
            var B:Number = 400 + marginY;      // bottom edge

            // floating sticks (faint hints at rest, they jump under the finger when touched)
            moveStick = new FloatStick(false);
            moveStick.setRest(L + 100, B - 95);
            layer.addChild(moveStick);

            aimStick = new FloatStick(true);
            aimStick.setRest(R - 130, B - 95); // keeps clear of the Android nav bar
            layer.addChild(aimStick);
            moveStick.visible = SHOW_STICKS;
            aimStick.visible = SHOW_STICKS;

            // stomp: invisible button right over the game's own "SPACE TO STOMP" bar in the HUD
            addBtn(new TouchBtn("", 32, "hud", 190, 36, ""), 105, 379);

            // character icons under the score counter (top right): key 1 / 2 / 3
            iconBtns = new Vector.<TouchBtn>();
            var ib:TouchBtn;
            ib = new TouchBtn("1", 49, "icon", 22, 0, "app:/char1.png");
            addBtn(ib, 470, 60);
            iconBtns.push(ib);
            ib = new TouchBtn("2", 50, "icon", 22, 0, "app:/char2.png");
            addBtn(ib, 522, 60);
            iconBtns.push(ib);
            ib = new TouchBtn("3", 51, "icon", 22, 0, "app:/char3.png");
            addBtn(ib, 574, 60);
            iconBtns.push(ib);
        }

        // In endless mode the game shows a timer under the score, so the icons go lower.
        private function placeIcons(endless:Boolean):void
        {
            var iy:Number = endless ? 90 : 60;
            for each (var b:TouchBtn in iconBtns)
            {
                b.y = iy;
            }
        }

        private function addBtn(b:TouchBtn, px:Number, py:Number):void
        {
            b.x = px;
            b.y = py;
            layer.addChild(b);
            buttons.push(b);
            b.addEventListener(MouseEvent.MOUSE_DOWN, onBtnMouseDown);
            b.addEventListener(TouchEvent.TOUCH_BEGIN, onBtnTouchBegin);
        }

        // ---------- error display (for debugging) ----------

        private function buildErrorField():void
        {
            errField = new TextField();
            errField.defaultTextFormat = new TextFormat("_sans", 11, 0xFF5555, true);
            errField.background = true;
            errField.backgroundColor = 0x000000;
            errField.multiline = true;
            errField.wordWrap = true;
            errField.selectable = false;
            errField.mouseEnabled = false;
            errField.x = 40;
            errField.y = 70;
            errField.width = 520;
            errField.visible = false;
            addChild(errField);
        }

        private function onUncaught(e:UncaughtErrorEvent):void
        {
            e.preventDefault();
            var msg:String;
            if (e.error is Error)
            {
                msg = "#" + Error(e.error).errorID + " " + Error(e.error).message;
            }
            else
            {
                msg = String(e.error);
            }
            showLine("[" + lastState + "] " + msg, true);
        }

        private function showLine(line:String, withDiag:Boolean):void
        {
            errLog[line] = (errLog[line] ? errLog[line] : 0) + 1;
            var text:String = "";
            var shown:int = 0;
            for (var k:String in errLog)
            {
                if (shown < 3)
                {
                    text += errLog[k] + "x " + k + "\n";
                    shown++;
                }
            }
            if (withDiag && errLog[line] == 1)
            {
                lastDiag = diagnose();
            }
            errField.text = text + lastDiag;
            errField.visible = true;
            errTime = getTimer();
        }

        // Looks for null objects around the card screen so an error can be located.
        private function diagnose():String
        {
            if (!gameUp)
            {
                return "diag: game not started yet";
            }
            var out:String = "diag: ";
            var dom:ApplicationDomain = loader.contentLoaderInfo.applicationDomain;
            try
            {
                var cm:* = menuInst.cardMenu;
                out += "cm:" + (cm == null ? "NULL" : "ok");
                out += " shower:" + (cm.cardShower == null ? "NULL" : "ok");
                out += " menuBtn:" + (cm.menuBtn == null ? "NULL" : "ok");
                out += " mute:" + (cm.muteBtn == null ? "NULL" : "ok");
                out += " kids:" + cm.numChildren;
            }
            catch (d1:Error)
            {
                out += " cmErr:" + d1.errorID;
            }
            try
            {
                var SC:Object = dom.getDefinition("SoundController");
                out += " | sfx:" + (SC.soundEffectChannel == null ? "NULL" : "ok");
                out += " cue:" + (SC.cueChannel == null ? "NULL" : "ok");
                out += " songCh:" + (SC.songChannel == null ? "NULL" : "ok");
                out += " song:" + (SC.song == null ? "NULL" : "ok");
                out += " next:" + (SC.nextSong == null ? "NULL" : "ok");
                out += " last:" + (SC.lastSong == null ? "NULL" : "ok");
            }
            catch (d2:Error)
            {
                out += " scErr:" + d2.errorID;
            }
            try
            {
                menuInst.cardMenu.checkCards();
                out += " | checkCards:ok";
            }
            catch (d3:Error)
            {
                out += " | checkCards:ERR" + d3.errorID;
            }
            return out;
        }

        // ---------- game state ----------

        // The game shows a preloader first and only creates itself (class Gumball) on frame 2.
        // Touching any game class before that would create its menus too early, before their
        // pictures are attached, and leave them empty. So wait until the game really runs.
        private function gameReady():Boolean
        {
            if (gameUp)
            {
                return true;
            }
            try
            {
                var c:* = loader.content;
                if (c == null)
                {
                    return false;
                }
                for (var i:int = 0; i < c.numChildren; i++)
                {
                    if (getQualifiedClassName(c.getChildAt(i)) == "Gumball")
                    {
                        gameUp = true;
                        return true;
                    }
                }
            }
            catch (err:Error)
            {
            }
            return false;
        }

        // current game screen name ("game", "mainMenu", "winScreen", ...) or ""
        private function currentState():String
        {
            if (!gameUp)
            {
                return "";
            }
            try
            {
                if (menuInst == null)
                {
                    var dom:ApplicationDomain = loader.contentLoaderInfo.applicationDomain;
                    var M:Object = dom.getDefinition("Menu");
                    menuInst = M.getInstance();
                }
                var st:String = menuInst.getState();
                return st == null ? "" : st;
            }
            catch (err:Error)
            {
            }
            return "";
        }

        // true only while a level is running (not menus, pause, death, results, tutorial popups)
        private function gameplayActive():Boolean
        {
            var s:String = currentState();
            if (s != "game" && s != "endless")
            {
                return false;
            }
            try
            {
                if (menuInst._paused)
                {
                    return false;
                }
            }
            catch (err:Error)
            {
            }
            return !popupShown();
        }

        // in-level tutorial / hint popups are added to the current menu clip
        private function popupShown():Boolean
        {
            try
            {
                if (popCls == null)
                {
                    popCls = loader.contentLoaderInfo.applicationDomain.getDefinition("PopUpMc") as Class;
                }
                var m:* = menuInst.getMenu("old");
                if (m == null)
                {
                    return false;
                }
                for (var i:int = 0; i < m.numChildren; i++)
                {
                    if (m.getChildAt(i) is popCls)
                    {
                        return true;
                    }
                }
            }
            catch (err:Error)
            {
            }
            return false;
        }

        // ---------- full-screen background (gameplay only) ----------

        // how much wider/taller than 600x400 the visible screen is, in game units
        private function computeMargins():void
        {
            var w:Number = stage.fullScreenWidth;
            var h:Number = stage.fullScreenHeight;
            var fw:Number = Math.max(w, h);
            var fh:Number = Math.min(w, h);
            if (fw <= 0 || fh <= 0)
            {
                return;
            }
            var sc:Number = Math.min(fw / 600, fh / 400);
            marginX = Math.max(0, (fw / sc - 600) / 2);
            marginY = Math.max(0, (fh / sc - 400) / 2);
        }

        // Takes a snapshot of the game, finds where its artwork ends on the left
        // and right, and fills the empty space with mirrored copies of the edge.
        private function refreshFill():void
        {
            if (marginX < 3)
            {
                return;
            }
            var cs:String = currentState();
            if (cs != "game" && cs != "endless")
            {
                clearFill();
                return;
            }
            var bmp:BitmapData = null;
            try
            {
                var W:int = Math.ceil(600 + 2 * marginX);
                var H:int = Math.ceil(400 + 2 * marginY);
                bmp = new BitmapData(W, H, true, 0x00000000);
                bmp.draw(loader, new Matrix(1, 0, 0, 1, marginX, marginY));
                var r:Rectangle = bmp.getColorBoundsRect(0xFF000000, 0xFF000000, true);
                if (r.width < 150 || r.height < 100)
                {
                    bmp.dispose();
                    return;
                }
                var sw:int = Math.min(60, int(r.width / 3));
                var lg:int = int(r.x);
                var rg:int = int(W - (r.x + r.width));

                clearFill();
                if (lg >= 2)
                {
                    var bl:Bitmap = buildFill(true, bmp, r, lg, sw, H);
                    bl.x = -marginX;
                    bl.y = -marginY;
                    backLayer.addChild(bl);
                }
                if (rg >= 2)
                {
                    var br:Bitmap = buildFill(false, bmp, r, rg, sw, H);
                    br.x = -marginX + r.x + r.width;
                    br.y = -marginY;
                    backLayer.addChild(br);
                }
            }
            catch (err:Error)
            {
            }
            if (bmp != null)
            {
                bmp.dispose();
            }
        }

        private function clearFill():void
        {
            while (backLayer.numChildren > 0)
            {
                var old:Bitmap = backLayer.removeChildAt(0) as Bitmap;
                if (old != null && old.bitmapData != null)
                {
                    old.bitmapData.dispose();
                }
            }
        }

        private function buildFill(left:Boolean, bmp:BitmapData, r:Rectangle, g:int, sw:int, H:int):Bitmap
        {
            var strip:BitmapData = new BitmapData(sw, H, true, 0x00000000);
            var srcX:int = left ? int(r.x) : int(r.x + r.width) - sw;
            strip.copyPixels(bmp, new Rectangle(srcX, 0, sw, H), new Point(0, 0));
            var bd:BitmapData = new BitmapData(g, H, true, 0x00000000);
            for (var j:int = 0; j * sw < g; j++)
            {
                var m:Matrix = new Matrix();
                var flipped:Boolean = (j % 2 == 0); // mirror every other tile so the seams match
                if (left)
                {
                    if (flipped)
                    {
                        m.a = -1;
                        m.tx = g - j * sw;
                    }
                    else
                    {
                        m.tx = g - (j + 1) * sw;
                    }
                }
                else
                {
                    if (flipped)
                    {
                        m.a = -1;
                        m.tx = (j + 1) * sw;
                    }
                    else
                    {
                        m.tx = j * sw;
                    }
                }
                bd.draw(strip, m);
            }
            strip.dispose();
            return new Bitmap(bd, "auto", true);
        }

        // ---------- touch input ----------

        private function isOurButton(t:Object):Boolean
        {
            var o:* = t;
            while (o != null)
            {
                if (o is TouchBtn)
                {
                    return true;
                }
                o = o.parent;
            }
            return false;
        }

        // A touch that starts on empty playfield becomes a stick: left half = move, right half = aim.
        private function grab(id:int, sx:Number, sy:Number):Boolean
        {
            if (sx < 90 && sy < TOP_SAFE)
            {
                return false; // top-left corner: the game's pause and mute buttons
            }
            var st:FloatStick = (sx < 300) ? moveStick : aimStick;
            if (st.count() == 0)
            {
                st.ids[id] = true;
                st.begin(sx, sy);
                if (st == aimStick)
                {
                    aimUpdate(sx, sy);
                }
            }
            return true;
        }

        private function onTouchBeginCapture(e:TouchEvent):void
        {
            if (firing || !layer.visible || isOurButton(e.target))
            {
                return;
            }
            grab(e.touchPointID, e.stageX, e.stageY);
        }

        private function onMouseDownCapture(e:MouseEvent):void
        {
            if (firing || !layer.visible || isOurButton(e.target))
            {
                return;
            }
            if (grab(-1, e.stageX, e.stageY))
            {
                e.stopImmediatePropagation(); // the game must not treat this as a throw click
            }
        }

        private function onBtnMouseDown(e:MouseEvent):void
        {
            e.stopPropagation();
            press(e.currentTarget as TouchBtn, -1);
        }

        private function onBtnTouchBegin(e:TouchEvent):void
        {
            e.stopPropagation();
            press(e.currentTarget as TouchBtn, e.touchPointID);
        }

        private function onTouchMove(e:TouchEvent):void
        {
            stickMove(e.touchPointID, e.stageX, e.stageY);
        }

        private function onMouseMoveCapture(e:MouseEvent):void
        {
            if (anyHeld())
            {
                stickMove(-1, e.stageX, e.stageY);
                // while a control is held, the game must not move its aim pointer to this finger
                e.stopImmediatePropagation();
            }
        }

        private function onTouchEnd(e:TouchEvent):void
        {
            release(e.touchPointID);
        }

        private function onMouseUp(e:MouseEvent):void
        {
            release(-1);
        }

        private function stickMove(id:int, sx:Number, sy:Number):void
        {
            if (moveStick.ids[id])
            {
                moveUpdate(sx, sy);
            }
            if (aimStick.ids[id])
            {
                aimUpdate(sx, sy);
            }
        }

        private function press(b:TouchBtn, id:int):void
        {
            var wasUp:Boolean = (b.count() == 0);
            b.ids[id] = true;
            if (!wasUp)
            {
                return;
            }
            b.setDown(true);
            if (b.key != 0)
            {
                sendKey(KeyboardEvent.KEY_DOWN, b.key);
            }
        }

        private function release(id:int):void
        {
            for each (var b:TouchBtn in buttons)
            {
                if (b.ids[id])
                {
                    delete b.ids[id];
                    if (b.count() == 0)
                    {
                        b.setDown(false);
                        if (b.key != 0)
                        {
                            sendKey(KeyboardEvent.KEY_UP, b.key);
                        }
                    }
                }
            }
            if (moveStick.ids[id])
            {
                delete moveStick.ids[id];
                if (moveStick.count() == 0)
                {
                    moveStick.end();
                    stickReset();
                }
            }
            if (aimStick.ids[id])
            {
                delete aimStick.ids[id];
                if (aimStick.count() == 0)
                {
                    aimUpdate(lastSX, lastSY);
                    aimStick.end();
                    fireDelay = 2; // let the game update its aim angle first, then throw
                }
            }
        }

        private function releaseAll(e:Event = null):void
        {
            for each (var b:TouchBtn in buttons)
            {
                if (b.count() > 0)
                {
                    b.ids = {};
                    b.setDown(false);
                    if (b.key != 0)
                    {
                        sendKey(KeyboardEvent.KEY_UP, b.key);
                    }
                }
            }
            moveStick.ids = {};
            moveStick.end();
            stickReset();
            aimStick.ids = {};
            aimStick.end();
        }

        private function anyHeld():Boolean
        {
            if (moveStick.count() > 0 || aimStick.count() > 0)
            {
                return true;
            }
            for each (var b:TouchBtn in buttons)
            {
                if (b.count() > 0)
                {
                    return true;
                }
            }
            return false;
        }

        // ---------- keys ----------

        private function sendKey(type:String, code:int):void
        {
            stage.dispatchEvent(new KeyboardEvent(type, true, false, code, code));
        }

        // sends a key event only when its state actually changes
        private function setKey(code:int, down:Boolean):void
        {
            if (Boolean(keyHeld[code]) == down)
            {
                return;
            }
            keyHeld[code] = down;
            sendKey(down ? KeyboardEvent.KEY_DOWN : KeyboardEvent.KEY_UP, code);
        }

        // ---------- movement stick (left half) ----------

        private function moveUpdate(sx:Number, sy:Number):void
        {
            var dx:Number = sx - moveStick.ox;
            var dy:Number = sy - moveStick.oy;
            var len:Number = Math.sqrt(dx * dx + dy * dy);
            moveStick.moveKnob(dx, dy);

            var goLeft:Boolean = false;
            var goRight:Boolean = false;
            var goUp:Boolean = false;
            var goDown:Boolean = false;
            if (len > 12)
            {
                var t:Number = len * 0.38;
                goLeft = dx < -t;
                goRight = dx > t;
                goUp = dy < -t;
                goDown = dy > t;
            }
            setKey(65, goLeft);  // A
            setKey(68, goRight); // D
            setKey(87, goUp);    // W
            setKey(83, goDown);  // S
        }

        private function stickReset():void
        {
            setKey(65, false);
            setKey(68, false);
            setKey(87, false);
            setKey(83, false);
        }

        // ---------- aim stick (right half) ----------

        // While the finger is down the game's aim arrow follows it; lifting the finger throws.
        //   AIM_LIKE_MOUSE = false: the arrow points the way the finger moved from where it touched down,
        //                           so every direction works even though the right half is far from the player.
        //   AIM_LIKE_MOUSE = true : the arrow points at the finger itself, like a mouse cursor.
        private function aimUpdate(sx:Number, sy:Number):void
        {
            lastSX = sx;
            lastSY = sy;
            aimStick.x = sx;
            aimStick.y = sy;
            var ptr:* = getPointer();
            if (ptr == null)
            {
                return;
            }
            try
            {
                if (AIM_LIKE_MOUSE)
                {
                    ptr.updateMousePosition(sx, sy);
                }
                else
                {
                    var dx:Number = sx - aimStick.ox;
                    var dy:Number = sy - aimStick.oy;
                    var len:Number = Math.sqrt(dx * dx + dy * dy);
                    if (len >= 8)
                    {
                        var p:* = ptr.getPlayerXY();
                        ptr.updateMousePosition(p.x + dx / len * 300, p.y + dy / len * 300);
                    }
                }
            }
            catch (err:Error)
            {
            }
        }

        private function getPointer():*
        {
            try
            {
                var dom:ApplicationDomain = loader.contentLoaderInfo.applicationDomain;
                var W:Object = dom.getDefinition("World");
                var player:* = W.getInstance().getPlayer();
                if (player == null)
                {
                    return null;
                }
                return player.controls.getPointer();
            }
            catch (err:Error)
            {
            }
            return null;
        }

        // ---------- per-frame work ----------

        private function onFrame(e:Event):void
        {
            if (errField.visible && getTimer() - errTime > 25000)
            {
                errField.visible = false;
                errLog = {};
                lastDiag = "";
            }

            if (!gameReady())
            {
                return;
            }

            var curState:String = currentState();
            if (curState != lastState)
            {
                lastState = curState;
                placeIcons(curState == "endless");
                if (curState == "game" || curState == "endless")
                {
                    fillT1 = 8;   // extended background only while playing a level
                    fillT2 = 50;  // refresh once more after animations settle
                }
                else
                {
                    fillT1 = 0;
                    fillT2 = 0;
                    clearFill();
                }
            }
            if (fillT1 > 0)
            {
                fillT1--;
                if (fillT1 == 0)
                {
                    refreshFill();
                }
            }
            if (fillT2 > 0)
            {
                fillT2--;
                if (fillT2 == 0)
                {
                    refreshFill();
                }
            }

            var show:Boolean = gameplayActive();
            if (show != layer.visible)
            {
                layer.visible = show;
                if (!show)
                {
                    releaseAll();
                    fireDelay = 0;
                }
            }

            if (fireDelay > 0)
            {
                fireDelay--;
                if (fireDelay == 0)
                {
                    // the game's own click handler checks that it is active and has balls
                    firing = true;
                    stage.dispatchEvent(new MouseEvent(MouseEvent.MOUSE_DOWN, true, false, lastSX, lastSY));
                    firing = false;
                }
            }
        }
    }
}

import flash.display.Bitmap;
import flash.display.DisplayObject;
import flash.display.Loader;
import flash.display.LoaderInfo;
import flash.display.Sprite;
import flash.events.Event;
import flash.events.IOErrorEvent;
import flash.net.URLRequest;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

// Touch marker.
//   move (left half):  invisible at rest; a ring with a knob appears under the finger while touched.
//   aim (right half):  a bowling ball that follows the finger; faint hint when idle.
class FloatStick extends Sprite
{
    public var ids:Object = {};
    public var ox:Number = 0;
    public var oy:Number = 0;
    private var restX:Number = 0;
    private var restY:Number = 0;
    private var restAlpha:Number = 0;
    private var knob:Sprite;

    public function FloatStick(isAim:Boolean)
    {
        mouseEnabled = false;
        mouseChildren = false;

        knob = new Sprite();
        if (isAim)
        {
            knob.graphics.lineStyle(2, 0xFFFFFF, 0.9);
            knob.graphics.beginFill(0x15152A, 0.95);
            knob.graphics.drawCircle(0, 0, 26);
            knob.graphics.endFill();
            knob.graphics.lineStyle();
            knob.graphics.beginFill(0x000000, 0.95);
            knob.graphics.drawCircle(-5, -8, 3);
            knob.graphics.drawCircle(5, -8, 3);
            knob.graphics.drawCircle(0, 2, 3);
            knob.graphics.endFill();
            knob.graphics.beginFill(0xFFFFFF, 0.25);
            knob.graphics.drawCircle(-11, -13, 5);
            knob.graphics.endFill();
            restAlpha = 0.35;
        }
        else
        {
            graphics.lineStyle(2, 0xFFFFFF, 0.7);
            graphics.beginFill(0x000000, 0.25);
            graphics.drawCircle(0, 0, 52);
            graphics.endFill();
            knob.graphics.lineStyle(2, 0xFFFFFF, 0.9);
            knob.graphics.beginFill(0xFFFFFF, 0.35);
            knob.graphics.drawCircle(0, 0, 22);
            knob.graphics.endFill();
            restAlpha = 0;
        }
        addChild(knob);
        alpha = restAlpha;
    }

    public function setRest(px:Number, py:Number):void
    {
        restX = px;
        restY = py;
        x = px;
        y = py;
        ox = px;
        oy = py;
    }

    public function count():int
    {
        var n:int = 0;
        for (var k:String in ids)
        {
            n++;
        }
        return n;
    }

    public function begin(sx:Number, sy:Number):void
    {
        ox = sx;
        oy = sy;
        x = sx;
        y = sy;
        knob.x = 0;
        knob.y = 0;
        alpha = 0.9;
    }

    public function moveKnob(dx:Number, dy:Number):void
    {
        var len:Number = Math.sqrt(dx * dx + dy * dy);
        var maxR:Number = 40;
        if (len > maxR)
        {
            dx = dx / len * maxR;
            dy = dy / len * maxR;
        }
        knob.x = dx;
        knob.y = dy;
    }

    public function end():void
    {
        x = restX;
        y = restY;
        ox = restX;
        oy = restY;
        knob.x = 0;
        knob.y = 0;
        alpha = restAlpha;
    }
}

// Button: "strip" (wide label) or "icon" (round, with a picture loaded from the app folder).
class TouchBtn extends Sprite
{
    public var key:int;
    public var kind:String;
    public var ids:Object = {};
    private var rad:Number;
    private var labelField:TextField;
    private var glow:Sprite;

    public function TouchBtn(label:String, key:int, kind:String, w:Number, h:Number, iconPath:String)
    {
        this.key = key;
        this.kind = kind;
        this.rad = w;
        alpha = 0.8;

        if (kind == "strip")
        {
            graphics.lineStyle(2, 0xFFFFFF, 0.8);
            graphics.beginFill(0x000000, 0.45);
            graphics.drawRoundRect(-w / 2, -h / 2, w, h, 14, 14);
            graphics.endFill();
        }
        else if (kind == "hud")
        {
            // invisible tap area over a button that the game already draws; lights up while pressed
            graphics.beginFill(0x000000, 0.01);
            graphics.drawRoundRect(-w / 2, -h / 2, w, h, 10, 10);
            graphics.endFill();
            glow = new Sprite();
            glow.graphics.beginFill(0xFFFFFF, 0.35);
            glow.graphics.drawRoundRect(-w / 2, -h / 2, w, h, 10, 10);
            glow.graphics.endFill();
            glow.mouseEnabled = false;
            glow.visible = false;
            addChild(glow);
        }
        else
        {
            // almost invisible circle: the picture itself is the visible button, this is the tap area
            graphics.beginFill(0x000000, 0.01);
            graphics.drawCircle(0, 0, w);
            graphics.endFill();
        }

        if (label != "")
        {
            labelField = new TextField();
            labelField.defaultTextFormat = new TextFormat("_sans", kind == "strip" ? 15 : 22, 0xFFFFFF, true);
            labelField.selectable = false;
            labelField.mouseEnabled = false;
            labelField.autoSize = TextFieldAutoSize.CENTER;
            labelField.text = label;
            labelField.x = -labelField.width / 2;
            labelField.y = -labelField.height / 2;
            addChild(labelField);
        }

        if (iconPath != "")
        {
            var ld:Loader = new Loader();
            ld.contentLoaderInfo.addEventListener(Event.COMPLETE, onIcon);
            ld.contentLoaderInfo.addEventListener(IOErrorEvent.IO_ERROR, onIconError);
            ld.load(new URLRequest(iconPath));
        }
    }

    private function onIcon(e:Event):void
    {
        var info:LoaderInfo = e.target as LoaderInfo;
        var pic:DisplayObject = info.content;
        var side:Number = Math.max(pic.width, pic.height);
        var s:Number = (rad * 2.1) / side;
        pic.scaleX = s;
        pic.scaleY = s;
        pic.x = -pic.width / 2;
        pic.y = -pic.height / 2;
        if (pic is Bitmap)
        {
            Bitmap(pic).smoothing = true;
        }
        addChild(pic);
        if (labelField != null)
        {
            removeChild(labelField);
            labelField = null;
        }
    }

    private function onIconError(e:IOErrorEvent):void
    {
        // picture missing: fall back to a plain round button with the number
        graphics.lineStyle(2, 0xFFFFFF, 0.9);
        graphics.beginFill(0x000000, 0.4);
        graphics.drawCircle(0, 0, rad);
        graphics.endFill();
    }

    public function count():int
    {
        var n:int = 0;
        for (var k:String in ids)
        {
            n++;
        }
        return n;
    }

    public function setDown(d:Boolean):void
    {
        if (kind == "hud")
        {
            glow.visible = d;
            return;
        }
        scaleX = scaleY = d ? 0.9 : 1;
        alpha = d ? 1 : 0.8;
    }
}
