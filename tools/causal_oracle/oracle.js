// Reference answers from the real dagitty library (jtextor/dagitty, algorithm bundle r/inst/js/dagitty-alg.js).
// usage: DAGITTY_ALG=/path/to/dagitty-alg.js node oracle.js < cases.json > answers.json      (batch: array in, array out)
const fs = require('fs'), vm = require('vm');
vm.runInThisContext(fs.readFileSync(process.env.DAGITTY_ALG, 'utf8'));
const GA = DAGitty.GraphAnalyzer, GP = DAGitty.GraphParser;
const nm = vs => vs.map(v => v.id).sort();
const cases = JSON.parse(fs.readFileSync(0, 'utf8'));
const out = cases.map(req => {
  try {
    const g = GP.parseDot(req.dag);
    const r = {};
    r.adjustment = { sets: GA.listMsasTotalEffect(g, [], [], 100000).map(nm) };
    const can = GA.canonicalAdjustmentSet(g);
    r.canonical = { exists: can.length > 0, set: can.length ? nm(can[0]) : [] };
    r.isAdj = req.zsets.map(z => !!GA.isAdjustmentSet(g, z, []));
    r.dsep = req.queries.map(q => !GA.dConnected(g, q.x, q.y, q.z));
    r.implications = GA.listMinimalImplications(g, 100000).map(i => [i[0], i[1], i[2].map(nm)]);
    const ci = (g.getSources().length === 1 && g.getTargets().length === 1) ? GA.conditionalInstruments(g) : [];
    r.instruments = (ci || []).map(p => [p[0].id, nm(p[1])]);
    return r;
  } catch (e) { return { error: String(e) }; }
});
process.stdout.write(JSON.stringify(out));
