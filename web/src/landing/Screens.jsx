// Real app screenshots framed for the public site.
// Images live in web/public/screens/*.webp (2x captures of the seeded Park family).

/** A sleek phone bezel wrapping a real mobile app screenshot. */
export function PhoneShot({ src, width, height, alt, eager = false, priority, className = '', screenClass = '' }) {
  return (
    <div className={`rounded-[40px] bg-navy p-[7px] shadow-[0_32px_70px_-24px_rgb(16_27_54/0.55),0_4px_14px_-4px_rgb(16_27_54/0.25)] ring-1 ring-black/15 ${className}`}>
      <div className={`overflow-hidden rounded-[33px] bg-[#0b0d14] ring-1 ring-white/10 ${screenClass}`}>
        <div aria-hidden className="flex h-6 items-center justify-between bg-[#0b0d14] px-5 pt-1 text-[10px] font-semibold text-white/85 select-none">
          <span className="money">9:41</span>
          <span className="h-[14px] w-[58px] rounded-full bg-black ring-1 ring-white/8" />
          <span className="flex items-center gap-1">
            <span className="inline-block h-1.5 w-3 rounded-[2px] bg-white/80" />
          </span>
        </div>
        <img
          src={src}
          width={width}
          height={height}
          alt={alt}
          draggable={false}
          loading={eager ? 'eager' : 'lazy'}
          fetchPriority={priority}
          decoding="async"
          className="block w-full select-none object-cover object-top"
        />
      </div>
    </div>
  );
}

/** A real app screen rising from the bottom of a bento feature card. */
export function BentoShot({ src, width, height, alt, surface = 'bg-[#0b0d14]', className = '' }) {
  return (
    <div className={`overflow-hidden rounded-t-[26px] ${surface} shadow-[0_-14px_40px_-16px_rgb(16_27_54/0.35)] ring-1 ring-black/10 ${className}`}>
      <img
        src={src}
        width={width}
        height={height}
        alt={alt}
        draggable={false}
        loading="lazy"
        decoding="async"
        className="block h-full w-full select-none object-cover object-top"
      />
    </div>
  );
}
