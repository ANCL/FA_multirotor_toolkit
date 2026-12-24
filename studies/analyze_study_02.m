function analysis = analyze_study_02()
%ANALYZE_STUDY_02 Audit accepted P1 optima and export concise Study 02 results.
% Read-only with respect to accepted Study 02 MAT files and the optimizer.
% All individual measurements are retained in the audit CSVs.
% Two spin-independent measures test the analytical geometry of each bound:
%   thrust_triad_deviation_deg : distance of the six thrust directions from
%                                two triads spaced by 120 degrees about z_B,
%   q_i = norm(cross(p_i,u_i)) : effective moment arm of each rotor,
%   perpendicular_deviation_deg : |90 - acosd(p_i'*u_i/ell_i)|, the deviation
%                                of the angle between p_i and u_i from 90 deg.

setup_project();
model = default_model();
numerics = default_numerics();
settings = study_02_settings();
root = fileparts(fileparts(mfilename('fullpath')));
base = fullfile(root,'results','study_02');
table_dir = fullfile(base,'tables');
figure_dir = fullfile(base,'figures');
if ~isfolder(table_dir), mkdir(table_dir); end
if settings.make_figures && ~isfolder(figure_dir), mkdir(figure_dir); end
objectives = {'r_F0','sigma_min','condition_number'};
signs = model.reaction_signs(:).';
if numel(signs)~=6
    error('fa:Study02Signs','Expected six rotors.');
end
if ~isscalar(model.reaction_moment_ratio)
    error('fa:Study02Reaction','This analysis expects a scalar reaction-moment ratio.');
end

% Load numbered accepted entries, not the derived CSVs. No optimization.
accepted_data = cell(3,1);
counts = zeros(3,1);
for k=1:3
    accepted_data{k} = load_study_02_accepted(base,objectives{k});
    counts(k) = numel(accepted_data{k});
    if counts(k)==0
        error('fa:Study02Empty','No accepted configurations for %s.',objectives{k});
    end
end
n_total = sum(counts);
rotor_records = cell(6*n_total,1);
configuration_records = cell(n_total,1);
summary_records = cell(3,1);
plot_data = cell(3,1);
rotor_index = 0;
config_index = 0;

for k=1:3
    objective = objectives{k};
    accepted = accepted_data{k};
    n = counts(k);
    reference = analytical_reference(objective);
    thrust_points = zeros(6*n,2);
    arm_points = zeros(6*n,2);
    for j=1:n
        entry = accepted(j);
        g = entry.geometry;
        validate_geometry(g,objective,j);
        p = g.positions;
        u = g.directions;
        ell = g.radii(:).';
        eta = rad2deg(g.elevation(:)).';
        alpha = rad2deg(g.alpha(:)).';
        beta = rad2deg(g.beta(:)).';
        gamma = rad2deg(g.azimuth(:)).';

        % Both independent constructions of the effective moment arm.
        q = ell .* abs(cos(g.beta(:).'));
        q_vector = vecnorm(cross(p,u,1),2,1);
        q_error = abs(q-q_vector);
        % Angle between p_i and u_i; its deviation from 90 deg tests p_i'*u_i = 0.
        p_dot_u = sum(p.*u,1);
        perpendicular_deviation = abs(90-acosd(clamp(p_dot_u./ell)));
        if max(q_error)>1e-8
            error('fa:Study02MomentArm','Moment-arm identity failed in %s/%d.',objective,j);
        end

        % Re-evaluate physical constraints without modifying the stored entry.
        problem = make_design_problem('p1',objective,entry.normalization_group,model);
        x = entry.design_variables(:);
        if numel(x)~=28 || any(~isfinite(x))
            error('fa:Study02Variables','Invalid P1 variables in %s/%d.',objective,j);
        end
        [c,ceq] = design_constraints(x,problem,model,numerics);
        physical = max([0;c(:);abs(ceq(:));problem.lower_bounds(:)-x; ...
            x-problem.upper_bounds(:)]);
        stored_physical = entry.physical_constraint_violation;
        value = entry.objective_value;
        if strcmp(objective,'condition_number')
            signed_gap = value-reference;
        else
            signed_gap = reference-value;
        end
        gap = max(0,signed_gap);
        if ~isfinite(value) || ~isfinite(physical) || ...
                ~isfinite(stored_physical)
            error('fa:Study02Nonfinite','Nonfinite accepted data in %s/%d.',objective,j);
        end

        [A,Af] = allocation_matrix(g,model);
        Abar = normalized_allocation_matrix(A,model.characteristic_length);
        force_gram = Af*Af.';
        full_gram = Abar*Abar.';
        [eigenvectors,D] = eig((force_gram+force_gram.')/2);
        [lambda,order] = sort(real(diag(D)),'ascend');
        eigenvectors = eigenvectors(:,order);
        force_gains = sqrt(max(0,lambda)).';
        weak_vertical = NaN;
        weak_vertical_deg = NaN;
        if lambda(2)-lambda(1) > 1e-8*max(1,lambda(3))
            weak_vertical = abs(eigenvectors(3,1));
            weak_vertical_deg = acosd(clamp(weak_vertical));
        end
        delta_f = norm(force_gram-2*eye(3),'fro');
        delta_A = norm(full_gram-2*eye(6),'fro');
        % Conical reference is descriptive, NOT assumed necessary for r_F0.
        conical_residual = norm(force_gram-diag([8/3 8/3 2/3]),'fro');
        q_target = sqrt(1-model.reaction_moment_ratio^2);

        [triad_deviation,aligned_phi] = thrust_triad_deviation(u);
        % Figure points: projection of u_i with each triad aligned, and p_i
        % resolved perpendicular to and along its own thrust direction.
        points = 6*(j-1)+(1:6);
        lateral = vecnorm(u(1:2,:),2,1);
        thrust_points(points,:) = [lateral.*sind(aligned_phi); ...
            lateral.*cosd(aligned_phi)].';
        arm_points(points,:) = [q_vector; p_dot_u].';

        for i=1:6
            rotor_index = rotor_index+1;
            rotor_records{rotor_index} = struct( ...
                'objective',objective,'config_id',j, ...
                'attempt_number',entry.attempt_number, ...
                'rotor',i,'reaction_sign',signs(i), ...
                'ell',ell(i),'gamma_deg',gamma(i),'eta_deg',eta(i), ...
                'alpha_deg',alpha(i),'beta_deg',beta(i), ...
                'q_effective',q(i),'q_cross_product',q_vector(i), ...
                'q_identity_abs_error',q_error(i), ...
                'px',p(1,i),'py',p(2,i),'pz',p(3,i), ...
                'ux',u(1,i),'uy',u(2,i),'uz',u(3,i), ...
                'p_dot_u',p_dot_u(i), ...
                'perpendicular_deviation_deg',perpendicular_deviation(i));
        end

        config = struct('objective',objective,'config_id',j, ...
            'attempt_number',entry.attempt_number, ...
            'normalization_group',entry.normalization_group, ...
            'objective_value',value,'analytical_bound',reference, ...
            'signed_bound_gap',signed_gap,'absolute_bound_violation',gap, ...
            'relative_bound_gap',signed_gap/reference, ...
            'stored_absolute_bound_violation',entry.performance_bound_violation, ...
            'physical_constraint_violation',physical, ...
            'stored_physical_constraint_violation',stored_physical, ...
            'physical_recheck_abs_difference',abs(physical-stored_physical), ...
            'q_min',min(q),'q_mean',mean(q),'q_max',max(q), ...
            'q_identity_max_error',max(q_error), ...
            'q_vs_exact_isotropy_target_max',max(abs(q-q_target)), ...
            'force_gain_1',force_gains(1), ...
            'force_gain_2',force_gains(2), ...
            'force_gain_3',force_gains(3), ...
            'force_gram_xx',force_gram(1,1), ...
            'force_gram_yy',force_gram(2,2), ...
            'force_gram_zz',force_gram(3,3), ...
            'force_gram_xy',force_gram(1,2), ...
            'force_gram_xz',force_gram(1,3), ...
            'force_gram_yz',force_gram(2,3), ...
            'force_vertical_coupling',norm(force_gram(1:2,3)), ...
            'force_horizontal_eigenvalue_spread', ...
                hypot(force_gram(1,1)-force_gram(2,2),2*force_gram(1,2)), ...
            'force_weak_axis_abs_vertical_cos',weak_vertical, ...
            'force_weak_axis_vertical_angle_deg',weak_vertical_deg, ...
            'force_conical_reference_residual',conical_residual, ...
            'force_isotropy_residual_F',delta_f, ...
            'full_isotropy_residual_F',delta_A, ...
            'thrust_triad_deviation_deg',triad_deviation, ...
            'perpendicular_deviation_max_deg',max(perpendicular_deviation), ...
            'ell_min',min(ell),'ell_max',max(ell), ...
            'eta_min_deg',min(eta),'eta_max_deg',max(eta), ...
            'alpha_min_deg',min(alpha),'alpha_max_deg',max(alpha), ...
            'beta_min_deg',min(beta),'beta_max_deg',max(beta));
        % Store ALL six effective moment arms.
        for h=1:6
            config.(sprintf('q_%d',h)) = q(h);
        end
        config_index = config_index+1;
        configuration_records{config_index} = config;


    end

    % Summarize configuration-level values, not untracked pooled rotors.
    rows = configuration_records(config_index-n+1:config_index);
    local = struct2table(vertcat(rows{:}));
    % Compact manuscript summary: 1 row/objective. Ranges cover the complete
    % accepted sample.
    summary_records{k} = struct( ...
        'objective',objective, ...
        'accepted',n, ...
        'median_relative_bound_gap_percent', ...
            100*median(local.absolute_bound_violation)/reference, ...
        'min_triad_deviation_deg',min(local.thrust_triad_deviation_deg), ...
        'median_triad_deviation_deg',median(local.thrust_triad_deviation_deg), ...
        'max_triad_deviation_deg',max(local.thrust_triad_deviation_deg), ...
        'min_moment_arm',min(local.q_min), ...
        'max_moment_arm',max(local.q_max), ...
        'min_arm_length',min(local.ell_min), ...
        'max_arm_length',max(local.ell_max), ...
        'max_perpendicular_deviation_deg',max(local.perpendicular_deviation_max_deg), ...
        'max_force_isotropy_residual',max(local.force_isotropy_residual_F), ...
        'max_full_isotropy_residual',max(local.full_isotropy_residual_F));
    plot_data{k} = struct('thrust',thrust_points,'arm',arm_points, ...
        'deviation',local.thrust_triad_deviation_deg,'moment_arm',local.q_min, ...
        'perpendicular',local.perpendicular_deviation_max_deg);
    fprintf('  %-17s %d designs; max gap %.3g; max physical violation %.3g\n', ...
        objective,n,max(local.absolute_bound_violation), ...
        max(local.physical_constraint_violation));
end

rotors = struct2table(vertcat(rotor_records{:}));
configurations = struct2table(vertcat(configuration_records{:}));
summary = struct2table(vertcat(summary_records{:}));
writetable(rotors,fullfile(table_dir,'geometry_rotors.csv'));
writetable(configurations,fullfile(table_dir,'geometry_configurations.csv'));
writetable(summary,fullfile(table_dir,'study02_manuscript_summary.csv'));
fprintf('\nStudy 02 geometry at the performance bounds:\n');
for k=1:height(summary)
    fprintf(['  %-17s | triad deviation %.2f to %.2f deg | moment arm %.3f to %.3f', ...
        ' | perpendicular deviation <= %.2f deg\n'], ...
        summary.objective{k}, summary.min_triad_deviation_deg(k), ...
        summary.max_triad_deviation_deg(k), ...
        summary.min_moment_arm(k), summary.max_moment_arm(k), ...
        summary.max_perpendicular_deviation_deg(k));
end
if settings.make_figures
    make_diversity_figures(plot_data,figure_dir);
end
analysis = struct('rotors',rotors,'configurations',configurations, ...
    'summary',summary);
fprintf('Study 02 analysis: %d configurations | 3 CSV tables',height(configurations));
if settings.make_figures, fprintf(' | 7 figures (PDF and PNG)'); end
fprintf('\nTables: %s\n',table_dir);
if settings.make_figures, fprintf('Figures: %s\n',figure_dir); end
end

function ref = analytical_reference(name)
switch name
    case 'r_F0', ref = sqrt(2/3);
    case 'sigma_min', ref = sqrt(2);
    case 'condition_number', ref = 1;
    otherwise, error('fa:Study02Objective','Unknown objective: %s',name);
end
end

function validate_geometry(g,objective,j)
required = {'radii','azimuth','elevation','alpha','beta'};
if ~isequal(size(g.positions),[3 6]) || ...
        ~isequal(size(g.directions),[3 6]) || ...
        any(~isfinite(g.positions(:))) || any(~isfinite(g.directions(:))) || ...
        any(abs(vecnorm(g.directions,2,1)-1)>1e-8)
    error('fa:Study02Geometry','Invalid positions/directions in %s/%d.',objective,j);
end
for h=1:numel(required)
    name = required{h};
    if ~isfield(g,name)
        error('fa:Study02Geometry','Missing %s in %s/%d.',name,objective,j);
    end
    v = g.(name);
    if numel(v)~=6 || any(~isfinite(v(:)))
        error('fa:Study02Geometry','Invalid %s in %s/%d.',name,objective,j);
    end
end
if any(g.radii(:)<=0) || ...
        max(abs(vecnorm(g.positions,2,1)-g.radii(:).'))>1e-8
    error('fa:Study02Geometry','Inconsistent arm lengths in %s/%d.',objective,j);
end
end

function [deviation,aligned] = thrust_triad_deviation(u)
%THRUST_TRIAD_DEVIATION Distance from two triads spaced by 120 degrees (deg).
% phi is the angle from x_B to the projection of u onto the x_B-y_B plane.
% All ten divisions of the six rotors into two triads are tested, so the
% result does not depend on rotor numbering or spin. For each division, every
% triad is compared with its closest equally spaced triad. The result is the
% largest angular error of the best division. aligned contains phi after each
% triad of that division is rotated onto 0, 120, and 240 degrees.
if any(vecnorm(u(1:2,:),2,1)<1e-8)
    deviation = NaN;   % phi is undefined for a vertical thrust direction
    aligned = zeros(1,6);
    return;
end
phi = mod(rad2deg(atan2(u(2,:),u(1,:))),360);
partners = nchoosek(2:6,2);
deviation = inf;
aligned = phi;
for h=1:size(partners,1)
    first = [1 partners(h,:)];
    second = setdiff(1:6,first);
    [e1,c1] = spacing_error(phi(first));
    [e2,c2] = spacing_error(phi(second));
    if max(e1,e2)<deviation
        deviation = max(e1,e2);
        aligned(first) = phi(first)-c1;
        aligned(second) = phi(second)-c2;
    end
end
end

function [e,center] = spacing_error(phi)
% Largest distance to the closest set of three angles spaced by 120 degrees.
offset = sort(phi)-[0 120 240];
e = (max(offset)-min(offset))/2;
center = (max(offset)+min(offset))/2;
end

function y = clamp(x)
y = max(-1,min(1,x));
end

function make_diversity_figures(data,folder)
% Seven separate panels for LaTeX subfigures. The minimum-singular-value and
% condition-number designs are combined because both are isotropic.
% Each panel is exported at its final printed size.
blue = [0.18 0.40 0.61];
orange = [0.78 0.48 0.18];
isotropic = struct('thrust',[data{2}.thrust;data{3}.thrust], ...
    'arm',[data{2}.arm;data{3}.arm], ...
    'deviation',[data{2}.deviation;data{3}.deviation], ...
    'moment_arm',[data{2}.moment_arm;data{3}.moment_arm], ...
    'perpendicular',[data{2}.perpendicular;data{3}.perpendicular]);

plot_thrust_directions(data{1}.thrust,blue,folder,'diversity_thrust_r_F0');
plot_thrust_directions(isotropic.thrust,orange,folder,'diversity_thrust_isotropic');
plot_arms(data{1}.arm,blue,folder,'diversity_arm_r_F0');
plot_arms(isotropic.arm,orange,folder,'diversity_arm_isotropic');

labels = {'$J_{\mathrm F}$','$J_{\sigma},\ J_{\mathrm C}$'};
plot_distribution({data{1}.deviation,isotropic.deviation},{blue,orange}, ...
    0:2:80,0:10:80,'$\Delta_\varphi\ ({}^\circ)$',labels,'northeast', ...
    folder,'diversity_triad_deviation');
plot_distribution({data{1}.moment_arm,isotropic.moment_arm},{blue,orange}, ...
    (0:25)/25,0:0.2:1,'$\min_i\Vert p_i\times u_i\Vert_2$',labels,'northwest', ...
    folder,'diversity_moment_arm');
plot_distribution({data{1}.perpendicular,isotropic.perpendicular},{blue,orange}, ...
    0:2:90,0:10:90,'$\Delta_\perp\ ({}^\circ)$',labels,'northeast', ...
    folder,'diversity_perpendicular_deviation');
end

function plot_thrust_directions(points,color,folder,name)
% View from above: x_B points up and angles increase clockwise.
[fig,ax] = geometry_axes([-1.32 1.32],[-1.12 1.24]);
t = linspace(0,360,361);
plot(ax,cosd(t),sind(t),'Color',[0.6 0.6 0.6],'LineWidth',0.6);
scatter(ax,points(:,1),points(:,2),2,color,'filled','MarkerFaceAlpha',0.16);
angles = [0 120 240];
horizontal = {'center','left','right'};
vertical = {'bottom','top','top'};
for h=1:3
    d = [sind(angles(h)) cosd(angles(h))];
    plot(ax,[0 d(1)],[0 d(2)],'k--','LineWidth',0.5);
    text(ax,1.05*d(1),1.05*d(2),sprintf('$%d^\\circ$',angles(h)), ...
        'Interpreter','latex','FontSize',8, ...
        'HorizontalAlignment',horizontal{h},'VerticalAlignment',vertical{h});
end
export_plot(fig,folder,name,'image');
end

function plot_arms(points,color,folder,name)
% Horizontal axis: moment arm norm(cross(p_i,u_i)). Vertical axis: along u_i.
[fig,ax] = geometry_axes([-0.80 1.84],[-1.28 1.08]);
t = linspace(-90,90,181);
plot(ax,cosd(t),sind(t),'Color',[0.6 0.6 0.6],'LineWidth',0.6);
plot(ax,[0 0],[-1 1],'Color',[0.6 0.6 0.6],'LineWidth',0.6);
scatter(ax,points(:,1),points(:,2),2,color,'filled','MarkerFaceAlpha',0.16);
plot(ax,[0 1],[0 0],'k--','LineWidth',0.5);
plot(ax,[0 0],[0 0.45],'k-','LineWidth',1);
plot(ax,0,0.45,'k^','MarkerSize',3.5,'MarkerFaceColor','k');
text(ax,-0.08,0.34,'$u_i$','Interpreter','latex','FontSize',8, ...
    'HorizontalAlignment','right');
text(ax,1.08,0,'$90^\circ$','Interpreter','latex','FontSize',8);
plot(ax,[0 1],[-1.02 -1.02],'k-','LineWidth',0.5);
ticks = [0 0.5 1];
for h=1:3
    plot(ax,ticks(h)*[1 1],[-1.02 -1.06],'k-','LineWidth',0.5);
    text(ax,ticks(h),-1.08,sprintf('$%g$',ticks(h)),'Interpreter','latex', ...
        'FontSize',8,'HorizontalAlignment','center','VerticalAlignment','top');
end
export_plot(fig,folder,name,'image');
end

function [fig,ax] = geometry_axes(x_limits,y_limits)
fig = figure('Visible','off','Color','w', ...
    'Units','centimeters','Position',[2 2 4.0 3.6]);
ax = axes('Parent',fig,'Units','normalized','Position',[0 0 1 1]);
hold(ax,'on');
axis(ax,'equal');
axis(ax,[x_limits y_limits]);
axis(ax,'off');
end

function plot_distribution(values,colors,edges,ticks,axis_label,labels, ...
        legend_location,folder,name)
% Percentage of designs per bin. Every configuration must be counted.
fig = figure('Visible','off','Color','w', ...
    'Units','centimeters','Position',[2 2 8.8 3.6]);
ax = axes('Parent',fig);
hold(ax,'on');
handles = gobjects(2,1);
width = edges(2)-edges(1);
for k=1:2
    v = values{k};
    if any(~isfinite(v)) || min(v)<edges(1) || max(v)>edges(end)+1e-9
        error('fa:Study02Plot','Values outside the plotted range in %s.',name);
    end
    counts = histcounts(min(v,edges(end)),edges);
    if sum(counts)~=numel(v)
        error('fa:Study02Plot','Not all configurations were counted.');
    end
    handles(k) = bar(ax,edges(1:end-1)+width/2,100*counts(:).'/numel(v),1, ...
        'FaceColor',colors{k},'EdgeColor','w','LineWidth',0.3);
end
hold(ax,'off');
xlim(ax,[edges(1) edges(end)]);
set(ax,'XTick',ticks);
set(ax,'FontSize',8,'TickLabelInterpreter','latex', ...
    'Box','off','TickDir','out','LineWidth',0.75,'Layer','top', ...
    'YGrid','on','GridAlpha',0.12);
xlabel(ax,axis_label,'Interpreter','latex','FontSize',8.6);
ylabel(ax,'Configurations (\%)','Interpreter','latex','FontSize',8.6);
legend(ax,handles,labels,'Interpreter','latex','FontSize',7.8, ...
    'Location',legend_location,'Box','off');
export_plot(fig,folder,name,'vector');
end

function export_plot(fig,folder,name,content)
% Scatter panels use a high-resolution image to keep the PDF small.
try
    exportgraphics(fig,fullfile(folder,[name '.png']),'Resolution',600);
    if strcmp(content,'image')
        set(fig,'Units','centimeters');
        size_cm = fig.Position(3:4);
        set(fig,'PaperUnits','centimeters','PaperSize',size_cm, ...
            'PaperPosition',[0 0 size_cm],'InvertHardcopy','off');
        print(fig,fullfile(folder,[name '.pdf']),'-dpdf','-opengl','-r600');
    else
        exportgraphics(fig,fullfile(folder,[name '.pdf']), ...
            'ContentType',content,'Resolution',600);
    end
catch
    saveas(fig,fullfile(folder,[name '.png']));
    print(fig,fullfile(folder,[name '.pdf']),'-dpdf','-painters');
end
close(fig);
end
