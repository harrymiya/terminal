/** Keeps the user's history anchor fixed while output arrives; live mode follows the bottom edge. */
export class TerminalScrollState {
  private followingBottom: boolean = true;
  private anchoredTopRow: number = 0;

  firstVisibleRow(totalRows: number, viewportRows: number): number {
    const maxTop: number = Math.max(totalRows - Math.max(viewportRows, 1), 0);
    if (this.followingBottom) return maxTop;
    this.anchoredTopRow = Math.min(Math.max(this.anchoredTopRow, 0), maxTop);
    return this.anchoredTopRow;
  }

  scrollRows(deltaRows: number, totalRows: number, viewportRows: number): void {
    const maxTop: number = Math.max(totalRows - Math.max(viewportRows, 1), 0);
    const currentTop: number = this.firstVisibleRow(totalRows, viewportRows);
    const nextTop: number = Math.min(Math.max(currentTop + Math.trunc(deltaRows), 0), maxTop);
    this.anchoredTopRow = nextTop;
    this.followingBottom = nextTop === maxTop;
  }

  isFollowingBottom(): boolean {
    return this.followingBottom;
  }
}
