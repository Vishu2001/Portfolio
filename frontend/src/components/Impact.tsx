import { impact } from "@/data/profile";
import InstrumentDial from "./InstrumentDial";
import Reveal from "./Reveal";
import Section from "./Section";
import SpotlightCard from "./SpotlightCard";

// Each stat sits on a hairline dial whose needle sweeps in when the card scrolls into view.
export default function Impact() {
  return (
    <Section id="impact" number="02" eyebrow="Impact" title="Numbers I'm proud of.">
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {impact.map((item, i) => (
          <Reveal key={item.unit} delay={i * 100}>
            <SpotlightCard className="flex h-full flex-col items-center rounded-3xl p-7 text-center">
              <InstrumentDial percent={item.gauge} value={item.after} />
              <p className="mt-4 text-base font-medium">{item.unit}</p>
              <p className="mt-1 font-mono text-xs text-muted">
                {item.before ? (
                  <>
                    was <span className="line-through">{item.before}</span>
                  </>
                ) : (
                  " "
                )}
              </p>
              <p className="mt-3 text-sm text-muted">{item.note}</p>
            </SpotlightCard>
          </Reveal>
        ))}
      </div>
    </Section>
  );
}
