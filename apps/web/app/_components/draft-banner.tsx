/**
 * Banner shown at the top of every legal document while the text is a
 * template that has not been reviewed by qualified counsel.
 */
export function DraftBanner() {
  return (
    <p role="note" className="rounded-2xl border border-lime/40 bg-lime/10 px-5 py-3 text-sm font-bold text-lime">
      DRAFT — pending qualified legal review. This document describes the product&apos;s current implemented behavior and is
      not yet a binding legal text.
    </p>
  );
}

/** Inline marker for individual sections whose content still needs counsel. */
export function NeedsReview() {
  return (
    <span className="ml-2 rounded-md border border-lime/40 bg-lime/10 px-2 py-0.5 align-middle text-xs font-bold text-lime">
      needs legal review
    </span>
  );
}
