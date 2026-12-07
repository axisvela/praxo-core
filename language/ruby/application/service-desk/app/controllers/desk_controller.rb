class DeskController < ActionController::API
  before_action :authenticate
  rescue_from ServiceDesk::Denied, with: -> { render json: { error: 'denied' }, status: 403 }
  rescue_from ServiceDesk::Conflict, with: -> { render json: { error: 'already reviewed or inaccessible' }, status: 409 }
  rescue_from ArgumentError, JSON::ParserError, with: -> { render json: { error: 'invalid request or model output' }, status: 400 }
  rescue_from Praxo::Error, with: -> { render json: { error: 'agent failed' }, status: 502 }

  def index
    render json: { drafts: DeskDraft.where(tenant: @identity[:tenant]).order(:id), executions: 0 }
  end

  def create
    body = JSON.parse(request.raw_post)
    prompt = body['prompt']
    raise ArgumentError unless prompt.is_a?(String) && prompt.strip.length.between?(1, 2000)

    result = ServiceDesk::Agent.propose(tenant: @identity[:tenant], ticket_id: body['ticket_id'], prompt: prompt)
    draft = ServiceDesk::Store.create(@identity, body['ticket_id'], result[:proposal])
    render json: { id: draft.id, state: draft.state, trace: result[:trace], executions: 0 }, status: 201
  end

  def review
    decision = JSON.parse(request.raw_post)['decision']
    ServiceDesk::Store.review(@identity, params[:id], decision)
    render json: { id: params[:id], state: decision, executions: 0 }
  end

  private

  def authenticate
    credentials = [
      [ENV['DESK_ANALYST_TOKEN'], { name: 'analyst', tenant: 'acme', reviewer: false }],
      [ENV['DESK_REVIEWER_TOKEN'], { name: 'reviewer', tenant: 'acme', reviewer: true }],
      [ENV['DESK_OTHER_TOKEN'], { name: 'other', tenant: 'beta', reviewer: false }]
    ].reject { |token, _identity| token.to_s.empty? }
    tokens = credentials.map(&:first)
    raise ServiceDesk::Denied unless tokens.all? { |token| token.length >= 32 } && tokens.uniq.length == tokens.length

    supplied = request.headers['Authorization'].to_s.delete_prefix('Bearer ')
    match = credentials.find { |token, _identity| ActiveSupport::SecurityUtils.secure_compare(token, supplied) }
    unless request.headers['Authorization'].to_s.start_with?('Bearer ') && match
      render json: { error: 'authentication required' }, status: 401
      return
    end
    @identity = match.last
  end
end
