import HomeHeroMotion from "@/components/HomeHeroMotion"

export default function HomeHero() {
  return (
    <section className="py-section-md">
      <div className="mx-auto grid w-full max-w-site items-center gap-10 px-page-gutter lg:grid-cols-2 lg:px-12">
        <div className="max-w-2xl space-y-4">
          {/*
            No `uppercase` here: the brand is written "Learn for Good"
            everywhere else, and the utility was repainting it as
            "LEARN FOR GOOD". The letterspacing still gives the eyebrow
            its treatment without re-casing a name.
          */}
          <p className="text-sm font-bold tracking-[0.12em] text-spirit-leaf">
            學益 - Learn for Good
          </p>
          {/*
            The headline is a promise about the learner's progress, not an
            instruction to them -- imperative phrasing ("practise what you
            should practise") reads as scolding in Chinese.

            30 / 32 / 40px rather than the 40 / 32 / 48 it used to be. That
            earlier scale also shrank the heading from mobile to the sm
            breakpoint, which is backwards; this one only grows. At 40px
            the longer line is ~480px, so it still fits the hero's
            half-width column beside the motion graphic.
          */}
          <h1 className="text-3xl font-bold leading-tight text-spirit-canopy sm:text-4xl lg:text-spirit-display-sm">
            找到適合自己的學習節奏，
            <br />
            也讓努力帶來更多好事
          </h1>
          <p className="max-w-xl text-base leading-7 text-spirit-muted sm:text-lg">
            涵蓋高中、大學、公職及證照考試，依照你的作答表現，動態調整練習內容，掌握學習重點、追蹤成長。讓每一次努力不只累積知識，也有機會成為支持公益的力量。
          </p>
          {/*
            The three pillars, named once in a form that can be read at a
            glance. The prose above carries the promise; this carries the
            vocabulary the rest of the page (HomeFeature, HomeHighlights,
            /impact) uses for the same three things.
          */}
          <div className="max-w-xl rounded-xl border-l-4 border-spirit-leaf bg-spirit-mist px-5 py-4">
            <p className="text-base font-bold text-spirit-canopy">越練越懂你，學習更有方向。</p>
            <p className="mt-1 text-sm text-spirit-muted">個人化練習 × 學習分析 × 公益培育</p>
          </div>
        </div>

        <div className="order-first flex items-center justify-center lg:order-last">
          <HomeHeroMotion />
        </div>
      </div>
    </section>
  )
}
