package
{
    import flash.display.Loader;
    import flash.display.Sprite;
    import flash.display.StageScaleMode;
    import flash.events.Event;
    import flash.events.KeyboardEvent;
    import flash.events.MouseEvent;
    import flash.events.TouchEvent;
    import flash.net.URLRequest;
    import flash.system.ApplicationDomain;
    import flash.ui.Multitouch;
    import flash.ui.MultitouchInputMode;

    // Loads battle-bowlers.swf and puts touch buttons on top of it.
    // Buttons send the same keyboard events the game already listens to.
    public class BBTouchWrapper extends Sprite
    {
        private var loader:Loader;
        private var buttons:Vector.<TouchBtn>;
        private var aimBtn:TouchBtn;
        private var lastSX:Number = 0;
        private var lastSY:Number = 0;
        private var fireDelay:int = 0;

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
            loader.load(new URLRequest("app:/battle-bowlers.swf"));

            buildOverlay();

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
            var layer:Sprite = new Sprite();
            addChild(layer);

            // movement: W A S D
            addBtn(layer, new TouchBtn("W", 87, "pad", 26, 0), 80, 262);
            addBtn(layer, new TouchBtn("A", 65, "pad", 26, 0), 28, 318);
            addBtn(layer, new TouchBtn("S", 83, "pad", 26, 0), 80, 374);
            addBtn(layer, new TouchBtn("D", 68, "pad", 26, 0), 132, 318);

            // character switch: 1 2 3
            addBtn(layer, new TouchBtn("1", 49, "pad", 24, 0), 566, 140);
            addBtn(layer, new TouchBtn("2", 50, "pad", 24, 0), 566, 196);
            addBtn(layer, new TouchBtn("3", 51, "pad", 24, 0), 566, 252);

            // SPACE strip
            addBtn(layer, new TouchBtn("SPACE TO STOMP", 32, "strip", 170, 36), 300, 376);

            // bowling ball: hold + drag to aim, release to throw
            aimBtn = new TouchBtn("", 0, "aim", 46, 0);
            addBtn(layer, aimBtn, 540, 340);
        }

        private function addBtn(layer:Sprite, b:TouchBtn, px:Number, py:Number):void
        {
            b.x = px;
            b.y = py;
            layer.addChild(b);
            buttons.push(b);
            b.addEventListener(MouseEvent.MOUSE_DOWN, onBtnMouseDown);
            b.addEventListener(TouchEvent.TOUCH_BEGIN, onBtnTouchBegin);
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
        }

        private function onMouseMoveCapture(e:MouseEvent):void
        {
            if (anyHeld())
            {
                if (aimBtn.ids[-1])
                {
                    aim(e.stageX, e.stageY);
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
                var d:ApplicationDomain = loader.contentLoaderInfo.applicationDomain;
                var W:Object = d.getDefinition("World");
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

    public function setDown(d:Boolean):void
    {
        scaleX = scaleY = d ? 0.9 : 1;
        alpha = d ? 1 : 0.75;
    }
}
