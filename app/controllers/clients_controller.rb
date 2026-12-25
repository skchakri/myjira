class ClientsController < ApplicationController
  include ClientOverview

  def index
    all = Project.order(:name).map { |p| [ p, build_client_overview(p)[:stats] ] }
    tracked, untracked = all.partition { |_, s| s.values_at(:plans, :runs_total, :open_gaps).any?(&:positive?) }
    @summaries = tracked.sort_by { |p, s| [ -s[:critical_gaps], -s[:failed], -s[:open_gaps], -s[:blocked], p.name.downcase ] }
    @untracked = untracked.map(&:first)
  end

  def show
    @project = find_or_provision_project(params[:slug])
    overview = build_client_overview(@project)
    @plans        = overview[:plans]
    @latest_runs  = overview[:latest_runs]
    @open_gaps    = overview[:open_gaps]
    @stats        = overview[:stats]
  end
end
