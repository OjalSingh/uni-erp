import { pickTemplate, useTemplates } from '../templates.ts'
import type { PrintTemplate } from '../templates.ts'
import Watermark from '../components/Watermark.tsx'
import { useCallback, useEffect, useState } from 'react'
import type { ReactNode } from 'react'
import { api } from '../api.ts'
import PrintPage, { Selectable } from '../components/PrintPage.tsx'
import ScheduleSelect from '../components/ScheduleSelect.tsx'
import { INSTITUTE_NAME } from '../constants.ts'
import { errMsg } from '../format.ts'
import type { Schedule } from '../format.ts'
import { durationWords } from '../result.ts'
import type { Final, PartOne, ResultSummary } from '../result.ts'

interface SubjectMark {
  subject: string
  code?: string
  type: 'Theory' | 'Practical'
  maxMarks: number
  marks: number
}
interface Cert {
  _id: string
  rollNo?: string
  part: number
  subjectMarks: SubjectMark[]
  student: { enrollNo: string; name: string; fatherName?: string; image?: string; center?: { code?: string; name?: string } }
  course: { _id: string; name: string; parts: number; durationYears?: number; courseType?: { name: string } }
  schedule: { examTerm: string; year: number; session?: string }
  result: ResultSummary
  final: Final | null
  partOne: PartOne | null
}

interface Filters {
  centers: { _id: string; code: string; name: string; students: number }[]
  courses: { _id: string; name: string }[]
  byCenter: { center: string; course: string; students: number }[]
}

type Mode = 'stationery' | 'plain' | 'template'
type Paper = 'letter' | 'a4'

// Where the blanks sit on the printed stationery, as fractions of the page (x = start of the text, y = middle of the text line).
// Uploaded templates that use the same layout need no setup; a template with its own offsets uses Right/Down (mm).
const POS = {
  enroll: { x: 0.185, y: 0.224 },
  roll: { x: 0.878, y: 0.224 },
  date: { x: 0.095, y: 0.943 },
  statementDate: { x: 0.125, y: 0.936 },
  name: { x: 0.345, y: 0.481, w: 0.58 },
  father: { x: 0.21, y: 0.515, w: 0.48 },
  nameOne: { x: 0.324, y: 0.481, w: 0.61 },
  fatherOne: { x: 0.231, y: 0.509, w: 0.5 },
  division: { x: 0.294, y: 0.617 },
  divisionTheory: { x: 0.328, y: 0.627 },
  divisionPractical: { x: 0.738, y: 0.627 },
  photo: { x: 0.811, y: 0.055, w: 0.141, h: 0.134 },
  marks: { x: 0.05, y: 0.475, w: 0.9, h: 0.41 },
}
const divWord = (d?: string | null) => (d === 'I' ? 'First' : d === 'II' ? 'Second' : d === 'III' ? 'Third' : d ?? '')

type Spot = { x: number; y: number; w?: number; h?: number }
function At({ p, children, className = '' }: { p: Spot; children: ReactNode; className?: string }) {
  return (
    <div className={`tpl-at ${className}`} style={{ left: `${p.x * 100}%`, top: `${p.y * 100}%`, width: p.w ? `${p.w * 100}%` : undefined }}>
      {children}
    </div>
  )
}
const SETTINGS_KEY = 'uni-erp-certificate-print'
const today = () => new Date().toLocaleDateString('en-IN')
const titleCase = (s = '') => s.split(' ').map((w) => (w.includes('(') ? w : w.charAt(0).toUpperCase() + w.slice(1).toLowerCase())).join(' ')
const DIVISION_KEY = 'I Div.-60% & Above * II Div.-45% & Above * III Div.-33% & Above'

function Logo({ src }: { src: string }) {
  const [ok, setOk] = useState(true)
  return ok ? <img className="sheet-logo" src={src} alt="" onError={() => setOk(false)} /> : <span className="sheet-logo" />
}

// Everything marked "pre" is printed on the stationery already; in stationery mode it keeps its place but is not printed.
function Header({ session }: { session?: string }) {
  return (
    <header className="sheet-band pre">
      <Logo src="/branding/seal.png" />
      <div className="sheet-wordmark">
        <b>A.I.E.C.C.E.</b>
        <span>Advance Information in Early Childhood Care &amp; Education N.Delhi</span>
        <small>An ISO 9001:2015 Certified. Regd. by Govt. of NCT of Delhi Regn. No.: S60742</small>
      </div>
      <Logo src="/branding/uaf.png" />
      {session && <span className="sheet-year">YEAR {session.replace('-', ' - 20')}</span>}
    </header>
  )
}

function IdLine({ c }: { c: Cert }) {
  return (
    <div className="sheet-idline">
      <span>
        <span className="pre">Enrollment No. </span>
        <b>{c.student.enrollNo}</b>
      </span>
      <span>
        <span className="pre">Roll No. </span>
        <b>{c.rollNo}</b>
      </span>
    </div>
  )
}

function Titles({ c, title }: { c: Cert; title: string }) {
  return (
    <div className="pre sheet-titles">
      <h1>{INSTITUTE_NAME}</h1>
      <h2>{titleCase(c.course.courseType?.name)}</h2>
      <div className="sheet-rule">
        <span>{title}</span>
      </div>
      <h3>{c.course.name}</h3>
    </div>
  )
}

export function CertificateSheet({ c, mode, dx, dy, template }: { c: Cert; mode: Mode; dx: number; dy: number; template?: PrintTemplate }) {
  const duration = durationWords(c.course.durationYears)
  const theory = c.subjectMarks.filter((s) => s.type === 'Theory')
  const practical = c.subjectMarks.filter((s) => s.type === 'Practical')
  const multi = c.course.parts > 1
  if (template) {
    const one = !multi
    return (
      <section className="sheet template" style={{ backgroundImage: `url(${template.image})` }}>
        <div className="tpl-layer" style={{ transform: `translate(${dx + template.dx}mm, ${dy + template.dy}mm)` }}>
          <At p={POS.enroll}>{c.student.enrollNo}</At>
          <At p={POS.roll}>{c.rollNo}</At>
          <At p={one ? POS.nameOne : POS.name} className="tpl-line">{c.student.name}</At>
          <At p={one ? POS.fatherOne : POS.father} className="tpl-line">{c.student.fatherName}</At>
          {one ? (
            <>
              <At p={POS.divisionTheory} className="tpl-div">{divWord(c.result.theory.division)}</At>
              <At p={POS.divisionPractical} className="tpl-div">{divWord(c.result.practical.division)}</At>
            </>
          ) : (
            <At p={POS.division} className="tpl-div">{divWord(c.final?.division)}</At>
          )}
          <At p={POS.date}>{today()}</At>
        </div>
      </section>
    )
  }
  return (
    <section className={`sheet ${mode}`}>
      <Watermark className="pre" />
      <div className="sheet-inner" style={{ transform: `translate(${dx}mm, ${dy}mm)` }}>
        <Header session={c.schedule.session} />
        <IdLine c={c} />
        <Titles c={c} title="Certificate" />
        <p className="sheet-body">
          <span className="pre">This is to certify that </span>
          <u>{c.student.name}</u>
          <br />
          <span className="pre">D/o, S/o Shri </span>
          <u>{c.student.fatherName}</u>
          <span className="pre">
            {' '}
            has qualified the Final Examination as a regular/correspondence trainee of the {duration ? `${duration} ` : ''}diploma course in {c.course.name}
            {c.schedule.session ? ` in ${c.schedule.session} Session` : ''}.{' '}
          </span>
          <br />
          {multi ? (
            <>
              <span className="pre">She/He was placed in </span>
              <u>{divWord(c.final?.division)}</u>
              <span className="pre"> Division in the Final Examination (all parts together).</span>
            </>
          ) : (
            <>
              <span className="pre">She/He was placed in </span>
              <u>{divWord(c.result.theory.division)}</u>
              <span className="pre"> Division in Theory Paper and </span>
              <u>{divWord(c.result.practical.division)}</u>
              <span className="pre"> Division in Practicals.</span>
            </>
          )}
        </p>
        <div className="pre sheet-subjects">
          <h4>Subjects of Training Course :</h4>
          {theory.length > 0 && (
            <p>
              <i>Theory :</i> {theory.map((s) => `* ${s.subject}`).join(' ')}
            </p>
          )}
          {practical.length > 0 && (
            <p>
              <i>Practical :</i> {practical.map((s) => `* ${s.subject}`).join(' ')}
            </p>
          )}
        </div>
        <footer className="sheet-foot">
          <span>
            <span className="pre">Date : </span>
            {today()}
          </span>
          <span className="pre">Chairman</span>
          <span className="pre">Secretary</span>
        </footer>
        <div className="sheet-key pre">{DIVISION_KEY}</div>
      </div>
    </section>
  )
}

const WORD: Record<string, string> = { I: 'First', II: 'Second', III: 'Third' }
const ROMAN_NO = ['', 'I', 'II', 'III', 'IV']
const ORD = ['', 'Ist', 'IInd', 'IIIrd', 'IVth']
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1)

// Mark statement in the printed layout: Theory and Practical side by side, with the earlier part and a grand total for two-part courses
function MarksGrid({ c }: { c: Cert }) {
  const theory = c.subjectMarks.filter((s) => s.type === 'Theory')
  const practical = c.subjectMarks.filter((s) => s.type === 'Practical')
  const n = Math.max(theory.length, practical.length)
  const last = c.course.parts > 1 && c.part > 1
  const total = last && c.final ? c.final : c.result.total
  const division = c.result.incomplete ? null : total.division
  const resultText = c.result.incomplete ? 'Incomplete (some papers have no marks)' : !c.result.qualified || division === 'Fail' || !division ? 'Not qualified' : `Pass with ${WORD[division] ?? division} Division`
  const center = c.student.center?.name
  const perPart = c.course.durationYears && c.course.parts > 1 ? c.course.durationYears / c.course.parts : undefined
  const side = (list: SubjectMark[], i: number, b: ResultSummary['theory']) => {
    const s = list[i]
    return (
      <>
        <td className="c">{s?.code}</td>
        <td>{s?.subject}</td>
        <td className="c">{s?.maxMarks}</td>
        <td className="c">{s?.marks}</td>
        {i === 0 && (
          <td className="c mg-div" rowSpan={n}>
            {list.length > 0 && b.division ? (b.division === 'Fail' ? 'Fail' : WORD[b.division] ?? b.division) : ''}
          </td>
        )}
      </>
    )
  }
  return (
    <div className="mg">
      <div className="mg-who">
        <span>
          <b>NAME:</b> <u>{c.student.name}</u>
        </span>
        <span>
          <b>D/o, S/o:</b> <u>{c.student.fatherName}</u>
        </span>
      </div>
      <div className="mg-who">
        <span>
          <b>STUDY CENTRE:</b> <u>{center}</u>
        </span>
      </div>
      <table className="mg-table">
        <thead>
          <tr>
            <th colSpan={5}>Theory</th>
            <th colSpan={5}>Practical</th>
          </tr>
          <tr>
            <th rowSpan={2}>Paper</th>
            <th rowSpan={2}>Subject</th>
            <th colSpan={2}>Marks</th>
            <th rowSpan={2}>Division</th>
            <th rowSpan={2}>Paper</th>
            <th rowSpan={2}>Subject</th>
            <th colSpan={2}>Marks</th>
            <th rowSpan={2}>Division</th>
          </tr>
          <tr>
            <th>Max.</th>
            <th>Obt.</th>
            <th>Max.</th>
            <th>Obt.</th>
          </tr>
        </thead>
        <tbody>
          {Array.from({ length: n }, (_, i) => (
            <tr key={i}>
              {side(theory, i, c.result.theory)}
              {side(practical, i, c.result.practical)}
            </tr>
          ))}
          <tr className="mg-total">
            <td colSpan={2}>Total</td>
            <td className="c">{c.result.theory.max || ''}</td>
            <td className="c">{c.result.theory.max ? c.result.theory.obtained : ''}</td>
            <td />
            <td colSpan={2}>Total</td>
            <td className="c">{c.result.practical.max || ''}</td>
            <td className="c">{c.result.practical.max ? c.result.practical.obtained : ''}</td>
            <td />
          </tr>
        </tbody>
      </table>
      <table className="mg-foot">
        <tbody>
          <tr>
            <td rowSpan={3} className="mg-prev">
              {last && (
                <>
                  <b>Previous Details:</b>
                  <div>
                    Part {ROMAN_NO[c.part - 1]}
                    {perPart ? ` / ${cap(durationWords(perPart))} Diploma` : ''}
                  </div>
                  <b>{INSTITUTE_NAME}</b>
                </>
              )}
            </td>
            <td className="r">{last ? `Total Marks in Part-${ORD[c.part]}` : 'Total Marks'}</td>
            <td className="c">{c.result.total.max}</td>
            <td className="c">{c.result.total.obtained}</td>
          </tr>
          <tr>
            <td className="r">{last && c.partOne ? `Total Marks in Part-${ORD[c.part - 1]}` : ''}</td>
            <td className="c">{last && c.partOne ? c.partOne.total : ''}</td>
            <td className="c">{last && c.partOne ? c.partOne.obtained : ''}</td>
          </tr>
          <tr>
            <td className="r">
              <b>Grand Total</b>
            </td>
            <td className="c">{last && c.final ? c.final.max : c.result.total.max}</td>
            <td className="c">{last && c.final ? c.final.obtained : c.result.total.obtained}</td>
          </tr>
        </tbody>
      </table>
      <div className="mg-result">
        <b>Result:</b> {resultText}
      </div>
    </div>
  )
}

export function StatementSheet({ c, mode, dx, dy, template }: { c: Cert; mode: Mode; dx: number; dy: number; template?: PrintTemplate }) {
  const body = <MarksGrid c={c} />
  if (template) {
    return (
      <section className="sheet template" style={{ backgroundImage: `url(${template.image})` }}>
        <div className="tpl-layer" style={{ transform: `translate(${dx + template.dx}mm, ${dy + template.dy}mm)` }}>
          <At p={POS.enroll}>{c.student.enrollNo}</At>
          <At p={POS.roll}>{c.rollNo}</At>
          {c.student.image && (
            <div className="tpl-photo" style={{ left: `${POS.photo.x * 100}%`, top: `${POS.photo.y * 100}%`, width: `${POS.photo.w * 100}%`, height: `${POS.photo.h * 100}%` }}>
              <img src={c.student.image} alt="" />
            </div>
          )}
          <div className="tpl-marks" style={{ left: `${POS.marks.x * 100}%`, top: `${POS.marks.y * 100}%`, width: `${POS.marks.w * 100}%`, height: `${POS.marks.h * 100}%` }}>
            {body}
          </div>
          <At p={POS.statementDate}>{today()}</At>
        </div>
      </section>
    )
  }
  return (
    <section className={`sheet ${mode}`}>
      <Watermark className="pre" />
      <div className="sheet-inner" style={{ transform: `translate(${dx}mm, ${dy}mm)` }}>
        <Header session={c.schedule.session} />
        <IdLine c={c} />
        <Titles c={c} title="Mark's Statement" />
        {body}
        <footer className="sheet-foot stmt-foot">
          <span>
            <span className="pre">Date : </span>
            {today()}
          </span>
          <span className="pre">Checked By :</span>
          <span className="pre">Sign &amp; Stamp Centre Incharge</span>
          <span className="pre">Controller (exam)</span>
        </footer>
        <div className="sheet-key pre">{DIVISION_KEY}</div>
      </div>
    </section>
  )
}

function Notice({ children }: { children: string }) {
  return <p className="cert-notice no-print">{children}</p>
}

export default function Certificates() {
  const [schedules, setSchedules] = useState<Schedule[]>([])
  const [schedule, setSchedule] = useState('')
  const [search, setSearch] = useState('')
  const [center, setCenter] = useState('')
  const [course, setCourse] = useState('')
  const [eligibleOnly, setEligibleOnly] = useState(false)
  const [filters, setFilters] = useState<Filters>({ centers: [], courses: [], byCenter: [] })
  const [certs, setCerts] = useState<Cert[]>([])
  const [skip, setSkip] = useState<string[]>([])
  const [error, setError] = useState('')
  const templates = useTemplates()
  const [settings, setSettings] = useState<{ mode: Mode; paper: Paper; dx: number; dy: number }>(() => {
    try {
      return { mode: 'template', paper: 'letter', dx: 0, dy: 0, ...JSON.parse(localStorage.getItem(SETTINGS_KEY) || '{}') }
    } catch {
      return { mode: 'template', paper: 'letter', dx: 0, dy: 0 }
    }
  })

  const update = (patch: Partial<typeof settings>) => {
    const next = { ...settings, ...patch }
    setSettings(next)
    try { localStorage.setItem(SETTINGS_KEY, JSON.stringify(next)) } catch { /* storage unavailable: settings last for this visit */ }
  }

  useEffect(() => {
    api<Schedule[]>('/certificates/schedules').then(setSchedules).catch((e) => setError(errMsg(e)))
  }, [])

  // Centers and courses that have marks in the chosen schedule
  useEffect(() => {
    if (!schedule) return
    setCenter('')
    setCourse('')
    api<Filters>(`/certificates/filters?${new URLSearchParams({ schedule })}`).then(setFilters).catch((e) => setError(errMsg(e)))
  }, [schedule])

  // Once a center is chosen, only its own courses are offered
  const courseOptions = center ? filters.courses.filter((c) => filters.byCenter.some((b) => b.center === center && b.course === c._id)) : filters.courses

  const load = useCallback(() => {
    if (!schedule) return
    setError('')
    api<Cert[]>(`/certificates?${new URLSearchParams({ schedule, search, center, course })}`)
      .then((c) => { setCerts(c); setSkip([]) })
      .catch((e) => setError(errMsg(e)))
  }, [schedule, search, center, course])
  useEffect(load, [load])

  const eligible = (c: Cert) => !c.result.incomplete && c.result.qualified && c.part === c.course.parts && (c.course.parts === 1 || !!c.final)
  const shown = eligibleOnly ? certs.filter(eligible) : certs
  const toggle = (id: string) => setSkip((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]))

  return (
    <PrintPage
      title="Certificate Printing"
      controls={
        <>
          <ScheduleSelect schedules={schedules} value={schedule} onChange={setSchedule} />
          <label>
            Center (franchise){' '}
            <select value={center} onChange={(e) => { setCenter(e.target.value); setCourse('') }}>
              <option value="">All centers</option>
              {filters.centers.map((c) => (
                <option key={c._id} value={c._id}>
                  {c.code} - {c.name} ({c.students})
                </option>
              ))}
            </select>
          </label>
          <label>
            Course{' '}
            <select value={course} onChange={(e) => setCourse(e.target.value)}>
              <option value="">All courses</option>
              {courseOptions.map((c) => (
                <option key={c._id} value={c._id}>
                  {c.name}
                </option>
              ))}
            </select>
          </label>
          <label>
            <input type="checkbox" checked={eligibleOnly} onChange={(e) => setEligibleOnly(e.target.checked)} /> Only students who get a certificate
          </label>
          <input placeholder="Search by name, enrollment or roll no." aria-label="Search certificates" value={search} onChange={(e) => setSearch(e.target.value)} />
          <fieldset className="print-mode">
            <legend>Print on</legend>
            <label>
              <input type="radio" name="mode" checked={settings.mode === 'template'} onChange={() => update({ mode: 'template' })} /> Uploaded template for the session and course (built-in design if none)
            </label>
            <label>
              <input type="radio" name="mode" checked={settings.mode === 'stationery'} onChange={() => update({ mode: 'stationery' })} /> Pre-printed stationery (fills in the blanks only)
            </label>
            <label>
              <input type="radio" name="mode" checked={settings.mode === 'plain'} onChange={() => update({ mode: 'plain' })} /> Plain A4 (full design)
            </label>
            <label>
              Paper{' '}
              <select value={settings.paper} onChange={(e) => update({ paper: e.target.value as Paper })}>
                <option value="letter">Letter, 8.5 x 11 in (the supplied stationery)</option>
                <option value="a4">A4</option>
              </select>
            </label>
            <label>
              Move right (mm) <input type="number" step="0.5" style={{ width: 70 }} value={settings.dx} onChange={(e) => update({ dx: Number(e.target.value) || 0 })} />
            </label>
            <label>
              Move down (mm) <input type="number" step="0.5" style={{ width: 70 }} value={settings.dy} onChange={(e) => update({ dy: Number(e.target.value) || 0 })} />
            </label>
          </fieldset>
        </>
      }
      included={shown.filter((c) => !skip.includes(c._id)).length}
      total={shown.length}
      error={error}
      empty={schedules.length === 0 ? 'No results have been published yet. Publish a result first.' : 'No marks entered for this schedule.'}
    >
      <style>{`@page certificate { size: ${settings.paper === 'a4' ? 'A4 portrait' : '8.5in 11in'}; margin: 0 } .sheet { ${settings.paper === 'a4' ? '' : 'width: 215.9mm; height: 279.4mm;'} }`}</style>
      {shown.map((c) => {
        const label = `${c.student.name} (${c.rollNo})`
        const finalPart = c.part === c.course.parts
        const tplFor = (kind: 'certificate' | 'statement') => (settings.mode === 'template' ? pickTemplate(templates, kind, c.schedule.session, c.course._id, c.course.durationYears) : undefined)
        const modeFor = (t?: PrintTemplate): Mode => (settings.mode === 'template' ? (t ? 'template' : 'plain') : settings.mode)
        const certTpl = tplFor('certificate')
        const stmtTpl = tplFor('statement')
        const canCertify = !c.result.incomplete && c.result.qualified && finalPart && (c.course.parts === 1 || c.final)
        return (
          <Selectable key={c._id} on={!skip.includes(c._id)} onToggle={() => toggle(c._id)} label={label}>
            {c.result.incomplete ? (
              <Notice>{`${label}: marks are missing for ${c.result.missingPapers} paper(s). Complete the marks before printing.`}</Notice>
            ) : (
              <>
                {canCertify ? <CertificateSheet c={c} mode={modeFor(certTpl)} template={certTpl} dx={settings.dx} dy={settings.dy} /> : (
                  <Notice>
                    {!c.result.qualified ? `${label}: did not qualify, so only the mark statement is printed.` : !finalPart ? `${label}: a certificate is issued after the final part, so only the mark statement is printed.` : `${label}: Part 1 marks are not on record, so only the mark statement is printed.`}
                  </Notice>
                )}
                <StatementSheet c={c} mode={modeFor(stmtTpl)} template={stmtTpl} dx={settings.dx} dy={settings.dy} />
              </>
            )}
          </Selectable>
        )
      })}
    </PrintPage>
  )
}
