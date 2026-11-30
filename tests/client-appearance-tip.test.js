const assert = require("node:assert/strict");
const test = require("node:test");
const {createAppearanceTip} = require("../js/client-appearance-tip.js");
function verify(assert) {
  const data = new Map();
  const storage = {getItem:k=>data.get(k)??null,setItem:(k,v)=>data.set(k,v)};
  let theme="light", active=false, eligible=true, shown=null, switches=0;
  const visit = (store=storage) => createAppearanceTip({
    storage:store, canShow:()=>eligible, isWorkoutActive:()=>active, getTheme:()=>theme, canSwitch:()=>true,
    render:(target,accept,dismiss)=>{shown={target,accept,dismiss}}, hide:()=>{shown=null}, applyTheme:target=>{theme=target;switches++}
  });
  const first=visit(); first.sync();first.sync();assert(shown===null,"first visit / duplicate sync");
  visit().sync();assert(shown===null,"second visit");
  const third=visit();active=true;third.sync();assert(shown===null,"active workout suppresses tip");
  active=false;third.sync();assert(shown?.target==="dark","third eligible visit suggests dark");
  assert(theme==="light"&&switches===0,"no automatic theme changes");
  shown.accept();assert(theme==="dark"&&switches===1&&shown===null,"switch and dismiss");
  third.sync();assert(shown===null,"no immediate reciprocal suggestion");
  visit().sync();assert(shown?.target==="light","later visit suggests light");
  shown.dismiss();assert(theme==="dark"&&switches===1,"dismiss preserves preference");
  visit().sync();assert(shown===null,"dismiss persists");
  theme="light";visit().sync();assert(shown===null,"each direction appears once");
  data.clear();eligible=false;visit().sync();assert(data.size===0,"ineligible page does not count");
  eligible=true;const blocked={getItem:()=>null,setItem:()=>{throw Error("blocked")}};visit(blocked).sync();assert(shown===null,"storage errors fail closed");
}
test("appearance discovery: eligibility, three visits, persistence, reciprocal tip, opt-in switching and storage denial", () => verify((ok, label) => assert.ok(ok, label)));
