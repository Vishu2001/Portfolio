"use client";

import Image from "next/image";
import { useState } from "react";
import { experience } from "@/data/profile";
import Reveal from "./Reveal";
import Section from "./Section";
import Tag from "./Tag";

// Tabs: pick a company on the left (or top, on phones), see the details on the right.
export default function ExperienceList() {
  const [selected, setSelected] = useState(0);
  const job = experience[selected];

  return (
    <Section id="experience" number="03" eyebrow="Experience" title="Where I've shipped code.">
      <Reveal className="grid grid-cols-1 gap-6 md:grid-cols-[240px_1fr] md:gap-10">
        <div role="tablist" aria-label="Companies" className="flex gap-2 overflow-x-auto md:flex-col md:overflow-visible">
          {experience.map((j, i) => (
            <button
              key={j.company}
              role="tab"
              aria-selected={i === selected}
              onClick={() => setSelected(i)}
              className={`shrink-0 rounded-2xl border px-4 py-3 text-left transition-all md:px-5 md:py-4 ${
                i === selected
                  ? "border-accent/50 bg-accent/10"
                  : "border-border bg-surface hover:border-overlay/20"
              }`}
            >
              <span className={`block font-semibold ${i === selected ? "text-accent" : ""}`}>{j.company}</span>
              <span className="block font-mono text-xs text-muted">{j.period}</span>
            </button>
          ))}
        </div>

        {/* key={selected} re-mounts this block on every switch, replaying the fade-in */}
        <div
          key={selected}
          role="tabpanel"
          className="grid animate-[fadeIn_0.4s_ease] overflow-hidden rounded-3xl border border-border bg-surface sm:grid-cols-[minmax(0,0.8fr)_minmax(0,1.6fr)]"
        >
          {/* Accent panel: logo + headline number. text-background keeps contrast in both themes. */}
          <div className="relative flex flex-col justify-between overflow-hidden bg-gradient-to-br from-accent via-accent-2 to-accent-3 p-7 text-background">
            <div aria-hidden className="absolute -right-10 -bottom-16 h-56 w-56 rotate-12 rounded-[3rem] bg-white/15" />
            {job.logo && job.logoTile ? (
              <Image
                src={job.logo}
                alt={`${job.company} logo`}
                width={64}
                height={64}
                className="relative h-16 w-16 rounded-2xl object-cover ring-1 ring-black/10"
              />
            ) : (
              <div className="relative flex h-12 w-fit min-w-12 items-center justify-center rounded-full bg-white px-4">
                {job.logo ? (
                  <Image src={job.logo} alt={`${job.company} logo`} width={110} height={24} className="h-5 w-auto" />
                ) : (
                  <span className="font-mono text-sm font-bold text-black">{initials(job.company)}</span>
                )}
              </div>
            )}
            <div className="relative mt-14">
              <p className="text-5xl font-bold tracking-tight">{job.stat}</p>
              <p className="mt-1 text-sm font-medium opacity-80">{job.statLabel}</p>
            </div>
          </div>

          <div className="p-6 sm:p-9">
            <div className="flex items-start justify-between gap-3">
              <p className="font-mono text-xs text-muted">{job.period}</p>
              <span className="rounded-lg border border-border px-2.5 py-0.5 font-mono text-xs text-muted">
                {String(selected + 1).padStart(2, "0")} / {String(experience.length).padStart(2, "0")}
              </span>
            </div>
            <h3 className="mt-2 text-2xl font-bold tracking-tight sm:text-3xl">
              {job.role} <span className="text-gradient">@ {job.company}</span>
            </h3>
            <p className="mt-4 leading-7 text-muted">{job.summary}</p>
            <ul className="mt-6 space-y-3">
              {job.highlights.map((h) => (
                <li key={h} className="flex gap-3 leading-6">
                  <span className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-accent" />
                  {h}
                </li>
              ))}
            </ul>
            <div className="mt-7 flex flex-wrap gap-2">
              {job.tech.map((t) => (
                <Tag key={t}>{t}</Tag>
              ))}
            </div>
          </div>
        </div>
      </Reveal>
    </Section>
  );
}

// "Vijay Software Solution" → "VS", shown when a company has no logo file
function initials(company: string) {
  return company
    .split(" ")
    .map((w) => w[0])
    .join("")
    .slice(0, 2);
}
