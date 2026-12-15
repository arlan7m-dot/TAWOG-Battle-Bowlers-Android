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
    import flash.ui.Multitouch;
    import flash.ui.MultitouchInputMode;
    import flash.text.TextField;
    import flash.text.TextFormat;
    import flash.utils.getTimer;

    // Loads battle-bowlers.swf and puts touch controls on top of it.
    // Controls send the same keyboard events the game already listens to,
    // and are visible only while a level is actually being played.
    public class BBTouchWrapper extends Sprite
    {
        private var loader:Loader;
        private var layer:Sprite;
        private var buttons:Vector.<TouchBtn>;
        private var aimBtn:TouchBtn;
        private var stickBtn:TouchBtn;
        private var lastSX:Number = 0;
        private var lastSY:Number = 0;
        private var fireDelay:int = 0;
        private var keyHeld:Object = {};
        private var menuInst:Object = null;
        private var errField:TextField;
        private var errLog:Object = {};
        private var errTime:int = 0;
        private var marginX:Number = 0; // extra visible width on each side, in game units
        private var marginY:Number = 0;
        private var backLayer:Sprite;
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
            stage.frameRate = 22; // same as the original game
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

            // controls are placed at the real edges of the screen
            var L:Number = -marginX + 16;       // left edge of the visible area
            var R:Number = 600 + marginX - 56;  // right edge (keeps clear of the Android nav bar)
            var B:Number = 400 + marginY;       // bottom edge

            // movement joystick (W A S D)
            stickBtn = new TouchBtn("", 0, "stick", 58, 0);
            addBtn(layer, stickBtn, L + 64, B - 78);

            // character switch: 1 2 3
            addBtn(layer, new TouchBtn("1", 49, "pad", 24, 0), R - 46, B - 260);
            addBtn(layer, new TouchBtn("2", 50, "pad", 24, 0), R - 46, B - 204);
            addBtn(layer, new TouchBtn("3", 51, "pad", 24, 0), R - 46, B - 148);

            // SPACE strip
            addBtn(layer, new TouchBtn("SPACE TO STOMP", 32, "strip", 170, 36), 300, B - 24);

            // bowling ball: hold + drag to aim, release to throw
            aimBtn = new TouchBtn("", 0, "aim", 46, 0);
            addBtn(layer, aimBtn, R - 46, B - 60);
        }

        private function addBtn(parentLayer:Sprite, b:TouchBtn, px:Number, py:Number):void
        {
            b.x = px;
            b.y = py;
            parentLayer.addChild(b);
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
            errField.y = 4;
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
            var st:String = "?";
            try
            {
                st = menuInst.getState();
            }
            catch (err:Error)
            {
            }
            var line:String = "[" + st + "] " + msg;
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
            errField.text = text;
            errField.visible = true;
            errTime = getTimer();
        }

        // ---------- game state ----------

        // true only while a level is running (not menus, pause, death, results)
        private function gameplayActive():Boolean
        {
            try
            {
                if (menuInst == null)
                {
                    var dom:ApplicationDomain = loader.contentLoaderInfo.applicationDomain;
                    var M:Object = dom.getDefinition("Menu");
                    menuInst = M.getInstance();
                }
                var s:String = menuInst.getState();
                return (s == "game" || s == "endless") && !menuInst._paused;
            }
            catch (err:Error)
            {
            }
            return false;
        }

        // current game screen name ("game", "mainMenu", "winScreen", ...) or ""
        private function currentState():String
        {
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

        // ---------- full-screen background ----------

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

                while (backLayer.numChildren > 0)
                {
                    var old:Bitmap = backLayer.removeChildAt(0) as Bitmap;
                    if (old != null && old.bitmapData != null)
                    {
                        old.bitmapData.dispose();
                    }
                }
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

        // ---------- input ----------

        private function onBtnMouseDown(e:MouseEvent):void
        {
            e.stopPropagation(); // game must not treat this as a throw click
            press(e.currentTarget as TouchBtn, -1, e.stageX, e.stageY);
        }

        private function onBtnTouchBegin(e:TouchEvent):void
        {
            e.stopPropagation();
            press(e.currentTarget as TouchBtn, e.touchPointID, e.stageX, e.stageY);
        }

        private function onTouchMove(e:TouchEvent):void
        {
            if (aimBtn.ids[e.touchPointID])
            {
                aim(e.stageX, e.stageY);
            }
            if (stickBtn.ids[e.touchPointID])
            {
                stickUpdate(e.stageX, e.stageY);
            }
        }

        private function onMouseMoveCapture(e:MouseEvent):void
        {
            if (anyHeld())
            {
                if (aimBtn.ids[-1])
                {
                    aim(e.stageX, e.stageY);
                }
                if (stickBtn.ids[-1])
                {
                    stickUpdate(e.stageX, e.stageY);
                }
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

        private function press(b:TouchBtn, id:int, sx:Number, sy:Number):void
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
            if (b.kind == "aim")
            {
                aim(sx, sy);
            }
            if (b.kind == "stick")
            {
                stickUpdate(sx, sy);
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
                        if (b.kind == "stick")
                        {
                            stickReset();
                        }
                        if (b.kind == "aim")
                        {
                            aim(lastSX, lastSY);
                            fireDelay = 2; // let the game update its aim angle first
                        }
                    }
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
                    if (b.kind == "stick")
                    {
                        stickReset();
                    }
                }
            }
        }

        private function anyHeld():Boolean
        {
            for each (var b:TouchBtn in buttons)
            {
                if (b.count() > 0)
                {
                    return true;
                }
            }
            return false;
        }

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

        // ---------- movement joystick ----------

        private function stickUpdate(sx:Number, sy:Number):void
        {
            var dx:Number = sx - stickBtn.x;
            var dy:Number = sy - stickBtn.y;
            var len:Number = Math.sqrt(dx * dx + dy * dy);
            stickBtn.moveKnob(dx, dy);

            var goLeft:Boolean = false;
            var goRight:Boolean = false;
            var goUp:Boolean = false;
            var goDown:Boolean = false;
            if (len > 14)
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
            stickBtn.moveKnob(0, 0);
            setKey(65, false);
            setKey(68, false);
            setKey(87, false);
            setKey(83, false);
        }

        // ---------- aiming / throwing ----------

        // Ball button works like a stick: the direction from the button centre
        // to the finger is the throw direction.
        private function aim(sx:Number, sy:Number):void
        {
            lastSX = sx;
            lastSY = sy;
            var dx:Number = sx - aimBtn.x;
            var dy:Number = sy - aimBtn.y;
            var len:Number = Math.sqrt(dx * dx + dy * dy);
            if (len < 6)
            {
                return;
            }
            var ptr:* = getPointer();
            if (ptr == null)
            {
                return;
            }
            try
            {
                var p:* = ptr.getPlayerXY();
                ptr.updateMousePosition(p.x + dx / len * 300, p.y + dy / len * 300);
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

        private function onFrame(e:Event):void
        {
            if (errField.visible && getTimer() - errTime > 25000)
            {
                errField.visible = false;
                errLog = {};
            }

            var curState:String = currentState();
            if (curState != lastState)
            {
                lastState = curState;
                fillT1 = 8;   // refresh the extended background shortly after a screen change
                fillT2 = 50;  // and once more after animations settle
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
                    stage.dispatchEvent(new MouseEvent(MouseEvent.MOUSE_DOWN, true, false, lastSX, lastSY));
                }
            }
        }
    }
}

import flash.display.Sprite;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

class TouchBtn extends Sprite
{
    public var key:int;
    public var kind:String;
    public var ids:Object = {};
    public var knob:Sprite;
    public var maxR:Number = 40;

    public function TouchBtn(label:String, key:int, kind:String, w:Number, h:Number)
    {
        this.key = key;
        this.kind = kind;
        alpha = 0.75;

        if (kind == "strip")
        {
            graphics.lineStyle(2, 0xFFFFFF, 0.8);
            graphics.beginFill(0x000000, 0.45);
            graphics.drawRoundRect(-w / 2, -h / 2, w, h, 14, 14);
            graphics.endFill();
        }
        else if (kind == "aim")
        {
            graphics.lineStyle(3, 0xFFFFFF, 0.9);
            graphics.beginFill(0x15152A, 0.9);
            graphics.drawCircle(0, 0, w);
            graphics.endFill();
            graphics.lineStyle();
            graphics.beginFill(0x000000, 0.95);
            graphics.drawCircle(-9, -13, 5);
            graphics.drawCircle(9, -13, 5);
            graphics.drawCircle(0, 3, 5);
            graphics.endFill();
            graphics.beginFill(0xFFFFFF, 0.25);
            graphics.drawCircle(-20, -22, 8);
            graphics.endFill();
        }
        else if (kind == "stick")
        {
            graphics.lineStyle(2, 0xFFFFFF, 0.6);
            graphics.beginFill(0x000000, 0.3);
            graphics.drawCircle(0, 0, w);
            graphics.endFill();
            maxR = w * 0.7;
            knob = new Sprite();
            knob.graphics.lineStyle(2, 0xFFFFFF, 0.9);
            knob.graphics.beginFill(0xFFFFFF, 0.35);
            knob.graphics.drawCircle(0, 0, 24);
            knob.graphics.endFill();
            knob.mouseEnabled = false;
            addChild(knob);
        }
        else
        {
            graphics.lineStyle(2, 0xFFFFFF, 0.8);
            graphics.beginFill(0x000000, 0.45);
            graphics.drawCircle(0, 0, w);
            graphics.endFill();
        }

        if (label != "")
        {
            var tf:TextField = new TextField();
            tf.defaultTextFormat = new TextFormat("_sans", kind == "strip" ? 15 : 22, 0xFFFFFF, true);
            tf.selectable = false;
            tf.mouseEnabled = false;
            tf.autoSize = TextFieldAutoSize.CENTER;
            tf.text = label;
            tf.x = -tf.width / 2;
            tf.y = -tf.height / 2;
            addChild(tf);
        }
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

    public function moveKnob(dx:Number, dy:Number):void
    {
        if (knob == null)
        {
            return;
        }
        var len:Number = Math.sqrt(dx * dx + dy * dy);
        if (len > maxR)
        {
            dx = dx / len * maxR;
            dy = dy / len * maxR;
        }
        knob.x = dx;
        knob.y = dy;
    }

    public function setDown(d:Boolean):void
    {
        if (kind == "stick")
        {
            alpha = d ? 1 : 0.75;
            return;
        }
        scaleX = scaleY = d ? 0.9 : 1;
        alpha = d ? 1 : 0.75;
    }
}
